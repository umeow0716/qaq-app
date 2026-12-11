import 'package:qaq_app/src/connector/ischool_plus_connector.dart';
import 'package:qaq_app/src/model/ischoolplus/ischool_plus_announcement_json.dart';
import 'package:qaq_app/src/r.dart';
import 'package:qaq_app/ui/other/msg_dialog.dart';

import '../task.dart';
import 'iplus_system_task.dart';

class IPlusCourseAnnouncementTask extends IPlusSystemTask<List<ISchoolPlusAnnouncementJson>> {
  final String id;

  IPlusCourseAnnouncementTask(this.id) : super("IPlusCourseAnnouncementTask");

  @override
  Future<TaskStatus> execute() async {
    final status = await super.execute();
    if (status == TaskStatus.success) {
      super.onStart(R.current.getISchoolPlusCourseAnnouncement);
      final value = await fetchWithSession(() => ISchoolPlusConnector.getCourseAnnouncement(id));
      super.onEnd();
      switch (value.status) {
        case IPlusReturnStatus.success:
          result = value.result;
          return TaskStatus.success;
        case IPlusReturnStatus.fail:
        case IPlusReturnStatus.sessionExpired:
          return super.onError(R.current.getISchoolPlusCourseAnnouncementError);
        case IPlusReturnStatus.noPermission:
          final parameter = MsgDialogParameter(
            title: R.current.warning,
            dialogType: DialogType.info,
            desc: R.current.iPlusNoThisClass,
            okButtonText: R.current.sure,
            removeCancelButton: true,
          );
          return super.onErrorParameter(parameter);
      }
    }
    return status;
  }
}
