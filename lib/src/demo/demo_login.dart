import 'dart:convert';

import 'package:crypto/crypto.dart';

/// This only selects a local, synthetic dataset. It never grants a campus session.
enum DemoLogin {
  regular,
  rejected,
  accepted;

  static const _passwordHash = '044d141ec2672e56c3f45598f2eb853b8e341bd73efa9ecaaca1c3d2397c70c6';

  static DemoLogin check(String account, String password) {
    final demoAccount = account.trim().toLowerCase() == 'qaq-demo';
    final demoPassword = sha256.convert(utf8.encode(password)).toString() == _passwordHash;
    if (demoAccount && demoPassword) return accepted;
    // Neither half of the review login should be submitted to the university.
    if (demoAccount || demoPassword) return rejected;
    return regular;
  }
}
