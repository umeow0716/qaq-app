import 'package:qaq_app/src/connector/ischool_plus_connector.dart';
import 'package:qaq_app/src/model/ischoolplus/course_file_json.dart';
import 'package:qaq_app/src/r.dart';
import 'package:qaq_app/ui/other/msg_dialog.dart';

import '../task.dart';
import 'iplus_system_task.dart';

class IPlusCourseFileTask extends IPlusSystemTask<List<CourseFileJson>> {
  final String id;

  IPlusCourseFileTask(this.id) : super("IPlusCourseFileTask");

  @override
  Future<TaskStatus> execute() async {
    final status = await super.execute();
    if (status == TaskStatus.success) {
      super.onStart(R.current.getISchoolPlusCourseFile);
      final value = await fetchWithSession(() => ISchoolPlusConnector.getCourseFile(id));
      super.onEnd();
      switch (value.status) {
        case IPlusReturnStatus.success:
          result = value.result;
          return TaskStatus.success;
        case IPlusReturnStatus.fail:
        case IPlusReturnStatus.sessionExpired:
          return super.onError(R.current.getISchoolPlusCourseFileError);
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
