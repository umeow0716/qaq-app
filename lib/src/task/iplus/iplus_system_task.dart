import 'package:dio/dio.dart';
import 'package:qaq_app/src/connector/ischool_plus_connector.dart';
import 'package:qaq_app/src/connector/ischool_plus_access_guard.dart';
import 'package:qaq_app/src/r.dart';
import 'package:qaq_app/src/store/local_storage.dart';
import 'package:qaq_app/src/task/ntut/ntut_task.dart';
import 'package:qaq_app/src/task/task.dart';
import 'package:qaq_app/ui/other/msg_dialog.dart';

class IPlusSystemTask<T> extends NTUTTask<T> {
  IPlusSystemTask(String name, {this.showNetworkUnavailable = true, this.allowAutoVpn = true})
    : super("IPlusSystemTask $name");

  final bool showNetworkUnavailable;
  final bool allowAutoVpn;
  static bool isLogin = false;

  @override
  Future<TaskStatus> execute() async {
    final status = await super.execute();
    if (status != TaskStatus.success) return status;

    final accessRoute = await IStudyAccessGuard.route();
    if (accessRoute == IStudyAccessRoute.blocked) {
      if (!showNetworkUnavailable) return TaskStatus.shouldGiveUp;
      return onErrorParameter(
        MsgDialogParameter(
          title: IStudyAccessGuard.blockedTitle,
          desc: IStudyAccessGuard.blockedMessage,
          dialogType: DialogType.warning,
          removeCancelButton: true,
        ),
      );
    }
    if (accessRoute == IStudyAccessRoute.vpn && !allowAutoVpn) {
      return TaskStatus.shouldGiveUp;
    }

    return _ensureIStudyLogin();
  }

  Future<TaskStatus> _ensureIStudyLogin() async {
    if (isLogin) return TaskStatus.success;

    super.onStart(R.current.loginISchoolPlus);
    final ISchoolPlusConnectorStatus value;
    try {
      value = await _login();
    } catch (_) {
      return onError("ischool login error");
    } finally {
      super.onEnd();
    }

    //TODO: generate string for this
    switch (value) {
      case ISchoolPlusConnectorStatus.loginGetSSOIndexError:
        return onError("ischool login get SSO index error");
      case ISchoolPlusConnectorStatus.loginRedirectionError:
        return onError("ischool login redirection error");
      case ISchoolPlusConnectorStatus.loginSuccess:
        return TaskStatus.success;
    }
  }

  // Overlapping tasks wait for the same login. [isLogin] must only become true
  // once it has succeeded; otherwise the other task reads iStudy anonymously.
  static Future<ISchoolPlusConnectorStatus>? _loginInFlight;

  static Future<ISchoolPlusConnectorStatus> _login() => _loginInFlight ??= () async {
    final account = LocalStorage.instance.getAccount();
    ISchoolPlusConnectorStatus status;
    try {
      status = await ISchoolPlusConnector.login(account);
    } on DioException {
      status = await ISchoolPlusConnector.login(account);
    }
    isLogin = status == ISchoolPlusConnectorStatus.loginSuccess;
    return status;
  }().whenComplete(() => _loginInFlight = null);

  /// Runs [fetch], which must be safe to repeat. A failure is retried once, and
  /// an expired iStudy session gets one new login.
  Future<ReturnWithStatus<V>> fetchWithSession<V>(Future<ReturnWithStatus<V>> Function() fetch) async {
    var retried = false;
    var loggedInAgain = false;
    while (true) {
      final value = await fetch();
      if (value.status == IPlusReturnStatus.fail && !retried) {
        retried = true;
      } else if (value.status == IPlusReturnStatus.sessionExpired && !loggedInAgain) {
        loggedInAgain = true;
        isLogin = false;
        if (await _ensureIStudyLogin() != TaskStatus.success) return value;
      } else {
        return value;
      }
    }
  }

  @override
  Future<TaskStatus> onError(String message) {
    isLogin = false;
    return super.onError(message);
  }

  @override
  Future<TaskStatus> onErrorParameter(MsgDialogParameter parameter) {
    isLogin = false;
    return super.onErrorParameter(parameter);
  }
}
