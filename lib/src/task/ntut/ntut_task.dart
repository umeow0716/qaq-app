import 'dart:async';

import 'package:qaq_app/debug/log/log.dart';
import 'package:qaq_app/src/connector/ntut_connector.dart';
import 'package:qaq_app/src/portal/account_status.dart';
import 'package:qaq_app/src/r.dart';
import 'package:qaq_app/src/store/local_storage.dart';
import 'package:qaq_app/src/task/task.dart';
import 'package:qaq_app/ui/other/msg_dialog.dart';
import 'package:qaq_app/ui/other/route_utils.dart';

import '../dialog_task.dart';

class NTUTTask<T> extends DialogTask<T> {
  static bool _isLogin = false;

  // Tasks may overlap, e.g. when switching tabs while a list is still loading.
  // They share one check/login so that none clears cookies another is using.
  static Future<AccountStatus>? _sessionInFlight;

  static Future<AccountStatus> _ensureSession(String account, String password) =>
      _sessionInFlight ??= _establishSession(account, password).whenComplete(() => _sessionInFlight = null);

  static Future<AccountStatus> _establishSession(String account, String password) async {
    // Strictly check if the current session is still alive.
    // This is because the school's backend only allow one session at the same time.
    // So if current session was expired or hijacked by other client, we should try to login again.
    if (_isLogin && await NTUTConnector.checkSession()) return AccountStatus.normal;

    _isLogin = false;
    await NTUTConnector.clearSession();
    final loginResult = await NTUTConnector.login(account, password);
    _isLogin = loginResult.isSuccess;
    return loginResult.accountStatus;
  }

  NTUTTask(String name) : super("NTUTTask $name");

  static set isLogin(bool value) {
    _isLogin = value;
  }

  @override
  Future<TaskStatus> execute() async {
    final account = LocalStorage.instance.getAccount();
    final password = LocalStorage.instance.getPassword();

    if (account.isEmpty || password.isEmpty) {
      _isLogin = false;
      await LocalStorage.instance.logout();
      RouteUtils.toLoginScreen();
      return TaskStatus.shouldGiveUp;
    }

    try {
      super.onStart(_isLogin ? R.current.loading : R.current.loginNTUT);
      final AccountStatus accountStatus;
      try {
        accountStatus = await _ensureSession(account, password);
      } finally {
        super.onEnd();
      }

      return await _handleConnectorStatus(accountStatus);
    } catch (e, stackTrace) {
      // When some errors happened, such as server timeout, we directly return
      // an unknown type status to the error handle function.
      Log.error(e, stackTrace);
      return _handleConnectorStatus(AccountStatus.unknown);
    }
  }

  /// Handle the account status from the connector.
  ///
  /// If the login status is false, we will force the user to login again.
  /// Otherwise, we will show the error dialog to the user, but still let the user to continue the task.
  Future<TaskStatus> _handleConnectorStatus(AccountStatus status) async {
    final parameter = MsgDialogParameter(
      desc: R.current.unknownServerError,
      dialogType: DialogType.warning,
      removeCancelButton: true,
    );

    TaskStatus taskStatus = TaskStatus.shouldIgnore;
    bool shouldShowDialog = false;
    bool shouldLogout = false;
    bool shouldWipeData = false;

    switch (status) {
      case AccountStatus.normal:
        // If the status is normal, we will do nothing and let the task continue.
        taskStatus = TaskStatus.success;
        break;
      case AccountStatus.locked:
        // If the status is locked, we will prepare to show the error dialog.
        shouldShowDialog = true;
        // And we will not allow the user to continue the task.
        parameter.desc = R.current.accountLock;
        taskStatus = TaskStatus.shouldGiveUp;
        // Force to mark the login status as false, so that the user will be forced to login again.
        shouldLogout = true;
        break;
      case AccountStatus.receivedInvalidCredential:
        // If the status is credential invalid, we will prepare to show the error dialog.
        shouldShowDialog = true;
        // And we will not allow the user to continue the task.
        parameter.desc = R.current.accountPasswordError;
        parameter.okButtonText = R.current.restart;
        parameter.dialogType = DialogType.error;
        taskStatus = TaskStatus.shouldGiveUp;
        // Force to mark the login status as false, so that the user will be forced to login again.
        shouldLogout = true;
        shouldWipeData = true;
        break;
      case AccountStatus.passwordExpired:
        // If the status is password expired, we will prepare to show the error dialog.
        shouldShowDialog = true;
        // And we will not allow the user to continue the task.
        parameter.desc = R.current.passwordExpiredWarning;
        parameter.title = R.current.warning;
        taskStatus = TaskStatus.shouldGiveUp;
        // Force to mark the login status as false, so that the user will be forced to login again.
        shouldLogout = true;
        // Note that we don't need to wipe the data here, since the user can login again with the new password.
        // This is different from the credential invalid case.
        break;
      case AccountStatus.passwordWillExpired:
        // If the status is password expired, we will prepare to show the error dialog.
        shouldShowDialog = true;
        // But we will still let the user to continue the task, since the user may want to change the password,
        // or the password expiration time is not come yet.
        parameter.desc = R.current.passwordWillExpiredWarning;
        parameter.title = R.current.warning;
        taskStatus = TaskStatus.success;
        break;
      case AccountStatus.needsVerifyMobile:
        // login.do explicitly reports this as an unsuccessful login. Do not let
        // dependent tasks continue with a session that was never authenticated.
        shouldShowDialog = true;
        shouldLogout = true;
        parameter.desc = R.current.needsVerifyMobileWarning;
        parameter.dialogType = DialogType.info;
        parameter.title = R.current.warning;
        taskStatus = TaskStatus.shouldGiveUp;
        break;
      default:
        // If the status is unknown, we will prepare to show the error dialog.
        shouldShowDialog = true;
        parameter.desc = R.current.unknownServerError;
        break;
    }

    if (shouldWipeData) {
      await LocalStorage.instance.logout();
    } else if (shouldLogout) {
      await NTUTConnector.clearSession();
    }

    if (shouldLogout) {
      RouteUtils.toLoginScreen();
      // This is aim to invalidate the login status, prevent it use the previous one.
      _isLogin = false;
    }

    if (shouldShowDialog) {
      return await msgDialogShownResult(msgDialogParam: parameter, result: taskStatus);
    }

    return taskStatus;
  }

  @override
  Future<TaskStatus> onError(String message) {
    // This is aim to invalidate the login status, make it trigger the login task again.
    _isLogin = false;
    return super.onError(message);
  }

  @override
  Future<TaskStatus> onErrorParameter(MsgDialogParameter parameter) {
    // This is aim to invalidate the login status, make it trigger the login task again.
    _isLogin = false;
    return super.onErrorParameter(parameter);
  }
}
