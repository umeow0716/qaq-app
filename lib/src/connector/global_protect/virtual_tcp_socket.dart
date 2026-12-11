import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'global_protect_transport.dart';
import 'ipv4_tcp_codec.dart';
import 'virtual_byte_socket.dart';

typedef VirtualTcpTrace = void Function(String message);

class VirtualTcpSocket implements VirtualByteSocket {
  VirtualTcpSocket._({
    required this._transport,
    required this.localAddress,
    required this.remoteAddress,
    required this.localPort,
    required this.remotePort,
    required int initialSequence,
    required this.maxSegmentPayload,
    this._trace,
  }) : _sendSequence = initialSequence;

  final GlobalProtectTransport _transport;
  final VirtualTcpTrace? _trace;
  final InternetAddressValue localAddress;
  final InternetAddressValue remoteAddress;
  final int localPort;
  final int remotePort;
  final int maxSegmentPayload;
  final StreamController<Uint8List> _incoming = StreamController<Uint8List>();
  late final StreamSubscription<Uint8List> _packetSubscription;

  int _sendSequence;
  int _receiveSequence = 0;
  final Map<int, Uint8List> _outOfOrder = <int, Uint8List>{};
  int? _pendingFinSequence;
  bool _remoteFinConsumed = false;
  bool _connected = false;
  bool _closed = false;
  Future<void> _writeTail = Future<void>.value();

  // ESP runs over UDP, so any segment can be lost. Everything that consumes
  // sequence space stays here until the peer acknowledges it.
  static const Duration _initialRetransmitTimeout = Duration(milliseconds: 500);
  static const Duration _maxRetransmitTimeout = Duration(seconds: 4);
  static const int _maxRetransmits = 8;
  final Queue<_UnackedSegment> _unacked = Queue<_UnackedSegment>();
  Timer? _retransmitTimer;
  Duration _retransmitTimeout = _initialRetransmitTimeout;
  int _retransmits = 0;
  Completer<void>? _connectCompleter;

  @override
  Stream<Uint8List> get stream => _incoming.stream;
  bool get isConnected => _connected && !_closed;

  static Future<VirtualTcpSocket> connectIp({
    required GlobalProtectTransport transport,
    required String localAddress,
    required String remoteAddress,
    required int remotePort,
    int? localPort,
    Duration timeout = const Duration(seconds: 8),
    Random? random,
    int maxSegmentPayload = 1200,
    VirtualTcpTrace? trace,
  }) async {
    if (maxSegmentPayload <= 0 || maxSegmentPayload > 0xffff - 40) {
      throw ArgumentError.value(maxSegmentPayload, 'maxSegmentPayload');
    }
    final rng = random ?? Random.secure();
    final socket = VirtualTcpSocket._(
      transport: transport,
      localAddress: InternetAddressValue.parseIpv4(localAddress),
      remoteAddress: InternetAddressValue.parseIpv4(remoteAddress),
      localPort: localPort ?? (49152 + rng.nextInt(16384)),
      remotePort: remotePort,
      initialSequence: rng.nextInt(0x7fffffff),
      maxSegmentPayload: maxSegmentPayload,
      trace: trace,
    );
    await socket._connect(timeout);
    return socket;
  }

  Future<void> _connect(Duration timeout) async {
    _connectCompleter = Completer<void>();
    _packetSubscription = _transport.packets.listen(
      _handlePacket,
      onError: (Object error, StackTrace stackTrace) {
        if (!(_connectCompleter?.isCompleted ?? true)) {
          _connectCompleter!.completeError(error, stackTrace);
        } else {
          _incoming.addError(error, stackTrace);
        }
      },
      onDone: () {
        if (!(_connectCompleter?.isCompleted ?? true)) {
          _connectCompleter!.completeError(StateError('GlobalProtect data transport closed during TCP connect.'));
        }
        unawaited(close(sendFin: false));
      },
    );

    final synSequence = _sendSequence;
    try {
      await _sendReliably(flags: TcpFlags.syn, sequence: synSequence, length: 1);
      await _connectCompleter!.future.timeout(timeout);
    } on Object {
      await close(sendFin: false);
      rethrow;
    }
  }

  @override
  Future<void> write(Uint8List data) {
    if (data.isEmpty) return Future<void>.value();

    // The loopback TLS bridge can deliver multiple chunks without awaiting the
    // previous write. TCP sequence numbers are shared mutable state, so every
    // outbound application write must be serialized or two concurrent writes
    // can emit segments with the same sequence number. Copy the bytes because
    // the caller may reuse its buffer before the queued write runs.
    final copy = Uint8List.fromList(data);
    final operation = _writeTail.then((_) => _writeSerialized(copy));
    _writeTail = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return operation;
  }

  Future<void> _writeSerialized(Uint8List data) async {
    if (!isConnected) throw StateError('Virtual TCP socket is not connected.');

    var offset = 0;
    while (offset < data.length) {
      final remaining = data.length - offset;
      final chunkLength = remaining > maxSegmentPayload ? maxSegmentPayload : remaining;
      final isLast = offset + chunkLength == data.length;
      final chunk = Uint8List.sublistView(data, offset, offset + chunkLength);
      final sequence = _sendSequence;
      await _sendReliably(
        flags: TcpFlags.ack | (isLast ? TcpFlags.psh : 0),
        sequence: sequence,
        length: chunkLength,
        payload: chunk,
      );
      _sendSequence = _add32(sequence, chunkLength);
      offset += chunkLength;
    }
  }

  void _handlePacket(Uint8List rawPacket) {
    if (_closed) return;
    final packet = Ipv4TcpCodec.decode(rawPacket);
    if (packet == null || !_matches(packet)) return;

    _trace?.call(
      'RX seq=${packet.sequenceNumber} ack=${packet.acknowledgementNumber} '
      'flags=${_flagsText(packet.flags)} len=${packet.payload.length} win=${packet.windowSize}',
    );

    if (packet.rst) {
      final error = SocketException('Remote host reset the virtual TCP connection.');
      if (!(_connectCompleter?.isCompleted ?? true)) {
        _connectCompleter!.completeError(error);
      } else {
        _incoming.addError(error);
      }
      unawaited(close(sendFin: false));
      return;
    }

    if (!_connected) {
      if (!packet.syn || !packet.ack || packet.acknowledgementNumber != _add32(_sendSequence, 1)) return;
      _sendSequence = _add32(_sendSequence, 1);
      _receiveSequence = _add32(packet.sequenceNumber, 1);
      _connected = true;
      _handleAcknowledgement(packet.acknowledgementNumber);
      unawaited(_send(flags: TcpFlags.ack, sequence: _sendSequence, acknowledgement: _receiveSequence));
      _connectCompleter?.complete();
      return;
    }

    if (packet.ack) _handleAcknowledgement(packet.acknowledgementNumber);
    if (packet.syn) {
      // The peer retransmitted SYN-ACK because our handshake ACK was lost.
      unawaited(_send(flags: TcpFlags.ack, sequence: _sendSequence, acknowledgement: _receiveSequence));
      return;
    }

    final payloadLength = packet.payload.length;

    // FIN consumes one sequence number, but it must not close the byte stream
    // until every preceding byte has arrived. Real HTTP responses can reorder
    // the final data segment and FIN. Closing immediately on an out-of-order
    // FIN makes dart:io report "Connection closed while receiving data" even
    // though the missing TCP segment may arrive/retransmit moments later.
    if (packet.fin) {
      _pendingFinSequence = _add32(packet.sequenceNumber, payloadLength);
    }

    if (payloadLength > 0) {
      _handlePayload(packet.sequenceNumber, packet.payload);
    }

    _tryConsumePendingFin();
  }

  void _handlePayload(int sequence, Uint8List payload) {
    if (sequence == _receiveSequence) {
      _deliverPayload(payload);
      _drainOutOfOrder();
      _tryConsumePendingFin();
      return;
    }

    if (_sequenceBefore(sequence, _receiveSequence)) {
      // A retransmission may be re-segmented, so its tail can still be new.
      final overlap = (_receiveSequence - sequence) & 0xffffffff;
      if (overlap < payload.length) {
        _handlePayload(_receiveSequence, Uint8List.sublistView(payload, overlap));
        return;
      }
      _trace?.call('RX duplicate/overlap seq=$sequence expected=$_receiveSequence len=${payload.length}');
      unawaited(_send(flags: TcpFlags.ack, sequence: _sendSequence, acknowledgement: _receiveSequence));
      return;
    }

    // A later segment arrived first. Keep it until the gap is filled and send
    // a duplicate ACK advertising the next byte we still expect. This is
    // enough for TLS handshakes where certificate data is commonly split over
    // several TCP segments.
    _trace?.call('RX out-of-order seq=$sequence expected=$_receiveSequence len=${payload.length}');
    if (payload.length > (_outOfOrder[sequence]?.length ?? 0)) {
      _outOfOrder[sequence] = Uint8List.fromList(payload);
    }
    unawaited(_send(flags: TcpFlags.ack, sequence: _sendSequence, acknowledgement: _receiveSequence));
  }

  void _deliverPayload(Uint8List payload) {
    _receiveSequence = _add32(_receiveSequence, payload.length);
    _incoming.add(payload);
    unawaited(_send(flags: TcpFlags.ack, sequence: _sendSequence, acknowledgement: _receiveSequence));
  }

  void _drainOutOfOrder() {
    while (true) {
      int? start;
      for (final sequence in _outOfOrder.keys) {
        if (sequence == _receiveSequence || _sequenceBefore(sequence, _receiveSequence)) {
          start = sequence;
          break;
        }
      }
      if (start == null) return;
      final payload = _outOfOrder.remove(start)!;
      final overlap = (_receiveSequence - start) & 0xffffffff;
      if (overlap >= payload.length) continue;
      _trace?.call('RX drain out-of-order seq=$start len=${payload.length}');
      _deliverPayload(Uint8List.sublistView(payload, overlap));
    }
  }

  void _tryConsumePendingFin() {
    final finSequence = _pendingFinSequence;
    if (_remoteFinConsumed || finSequence == null || finSequence != _receiveSequence) {
      return;
    }

    _remoteFinConsumed = true;
    _pendingFinSequence = null;
    _receiveSequence = _add32(_receiveSequence, 1);
    unawaited(_ackRemoteFinAndClose());
  }

  Future<void> _ackRemoteFinAndClose() async {
    try {
      await _send(flags: TcpFlags.ack, sequence: _sendSequence, acknowledgement: _receiveSequence);
    } finally {
      await close(sendFin: false);
    }
  }

  Future<void> _sendReliably({required int flags, required int sequence, required int length, Uint8List? payload}) {
    // Registered before sending: the ACK may arrive before the send completes.
    _unacked.add(_UnackedSegment(flags: flags, sequence: sequence, end: _add32(sequence, length), payload: payload));
    if (_retransmitTimer == null) _armRetransmitTimer();
    return _send(
      flags: flags,
      sequence: sequence,
      acknowledgement: flags & TcpFlags.ack != 0 ? _receiveSequence : 0,
      payload: payload,
    );
  }

  void _handleAcknowledgement(int acknowledgement) {
    var advanced = false;
    while (_unacked.isNotEmpty && !_sequenceBefore(acknowledgement, _unacked.first.end)) {
      _unacked.removeFirst();
      advanced = true;
    }
    if (!advanced) return;

    final recovering = _retransmits > 0;
    _retransmits = 0;
    _retransmitTimeout = _initialRetransmitTimeout;
    _retransmitTimer?.cancel();
    _retransmitTimer = null;
    if (_unacked.isEmpty) return;
    // A partial ACK after a retransmission means the next segment was lost too.
    if (recovering) _retransmitFirst();
    _armRetransmitTimer();
  }

  void _armRetransmitTimer() {
    _retransmitTimer = Timer(_retransmitTimeout, () {
      _retransmitTimer = null;
      if (_closed || _unacked.isEmpty) return;
      if (_retransmits >= _maxRetransmits) {
        _failUnacknowledged();
        return;
      }
      _retransmits++;
      _retransmitFirst();
      final doubled = _retransmitTimeout * 2;
      _retransmitTimeout = doubled > _maxRetransmitTimeout ? _maxRetransmitTimeout : doubled;
      _armRetransmitTimer();
    });
  }

  void _retransmitFirst() {
    final segment = _unacked.first;
    _trace?.call('TX retransmit seq=${segment.sequence} attempt=$_retransmits');
    unawaited(
      _send(
        flags: segment.flags,
        sequence: segment.sequence,
        acknowledgement: segment.flags & TcpFlags.ack != 0 ? _receiveSequence : 0,
        payload: segment.payload,
      ).catchError((Object _) {
        // A dead transport reports itself through the packet stream; a
        // transient send failure is retried by the next timeout.
      }),
    );
  }

  void _failUnacknowledged() {
    const error = SocketException('Remote host stopped acknowledging the virtual TCP connection.');
    if (!(_connectCompleter?.isCompleted ?? true)) {
      _connectCompleter!.completeError(error);
    } else {
      _incoming.addError(error);
    }
    unawaited(close(sendFin: false));
  }

  static bool _sequenceBefore(int a, int b) => ((a - b) & 0xffffffff) > 0x7fffffff;

  bool _matches(Ipv4TcpPacket packet) =>
      packet.sourceAddress == remoteAddress &&
      packet.destinationAddress == localAddress &&
      packet.sourcePort == remotePort &&
      packet.destinationPort == localPort;

  Uint8List _synOptions() => Uint8List.fromList(<int>[
    2, // MSS option kind
    4, // MSS option length
    (maxSegmentPayload >> 8) & 0xff,
    maxSegmentPayload & 0xff,
  ]);

  Future<void> _send({required int flags, required int sequence, int acknowledgement = 0, Uint8List? payload}) async {
    final payloadLength = payload?.length ?? 0;
    _trace?.call(
      'TX seq=$sequence ack=$acknowledgement '
      'flags=${_flagsText(flags)} len=$payloadLength',
    );
    final packet = Ipv4TcpCodec.encode(
      sourceAddress: localAddress,
      destinationAddress: remoteAddress,
      sourcePort: localPort,
      destinationPort: remotePort,
      sequenceNumber: sequence,
      acknowledgementNumber: acknowledgement,
      flags: flags,
      payload: payload,
      tcpOptions: flags & TcpFlags.syn != 0 ? _synOptions() : null,
    );
    await _transport.sendIpv4(packet);
    _trace?.call(
      'TX sent seq=$sequence ack=$acknowledgement '
      'flags=${_flagsText(flags)} len=$payloadLength',
    );
  }

  static String _flagsText(int flags) {
    final names = <String>[];
    if (flags & TcpFlags.syn != 0) names.add('SYN');
    if (flags & TcpFlags.ack != 0) names.add('ACK');
    if (flags & TcpFlags.psh != 0) names.add('PSH');
    if (flags & TcpFlags.fin != 0) names.add('FIN');
    if (flags & TcpFlags.rst != 0) names.add('RST');
    return names.isEmpty ? 'NONE' : names.join('|');
  }

  @override
  Future<void> close({bool sendFin = true}) async {
    if (_closed) return;
    _closed = true;
    _retransmitTimer?.cancel();
    _retransmitTimer = null;
    _unacked.clear();

    Object? closeError;
    StackTrace? closeStackTrace;
    try {
      if (sendFin && _connected) {
        await _send(flags: TcpFlags.fin | TcpFlags.ack, sequence: _sendSequence, acknowledgement: _receiveSequence);
        _sendSequence = _add32(_sendSequence, 1);
      }
    } catch (error, stackTrace) {
      // The underlying GP transport may already be gone. Cleanup must still
      // complete so a failed FIN does not leave subscriptions/controllers
      // alive indefinitely.
      closeError = error;
      closeStackTrace = stackTrace;
    } finally {
      await _packetSubscription.cancel();

      // A single-subscription StreamController does not complete close() until
      // its done event can be delivered. If nobody ever listened to `stream`,
      // awaiting that Future would make socket.close() hang forever.
      final hasIncomingListener = _incoming.hasListener;
      final incomingClosed = _incoming.close();
      if (hasIncomingListener) {
        await incomingClosed;
      }
    }

    if (closeError != null) {
      Error.throwWithStackTrace(closeError, closeStackTrace!);
    }
  }

  static int _add32(int value, int increment) => (value + increment) & 0xffffffff;
}

class _UnackedSegment {
  const _UnackedSegment({required this.flags, required this.sequence, required this.end, this.payload});

  final int flags;
  final int sequence;
  final int end;
  final Uint8List? payload;
}
