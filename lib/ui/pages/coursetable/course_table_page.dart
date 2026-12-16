import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:auto_size_text/auto_size_text.dart';
import 'package:eva_icons_flutter/eva_icons_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:qaq_app/debug/log/log.dart';
import 'package:qaq_app/src/config/app_config.dart';
import 'package:qaq_app/src/model/course/course_class_json.dart';
import 'package:qaq_app/src/model/coursetable/course_table_json.dart';
import 'package:qaq_app/src/r.dart';
import 'package:qaq_app/src/store/local_storage.dart';
import 'package:qaq_app/src/task/course/course_classroom_resolution_task.dart';
import 'package:qaq_app/src/task/course/course_semester_task.dart';
import 'package:qaq_app/src/task/course/course_table_task.dart';
import 'package:qaq_app/src/task/course/shared_course_table_task.dart';
import 'package:qaq_app/src/task/iplus/iplus_subscribe_notice_task.dart';
import 'package:qaq_app/src/task/task_flow.dart';
import 'package:qaq_app/ui/other/my_toast.dart';
import 'package:qaq_app/ui/other/route_utils.dart';
import 'package:qaq_app/ui/pages/coursetable/course_table_control.dart';
import 'package:qaq_app/ui/pages/coursetable/over_repaint_boundary.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:flutter_staggered_animations/flutter_staggered_animations.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sprintf/sprintf.dart';

class CourseTablePage extends StatefulWidget {
  const CourseTablePage({super.key, this.onCourseSelected, this.onBeforeSemesterChange}) : preview = null;

  const CourseTablePage.preview({
    super.key,
    required CourseTableJson table,
    required ValueChanged<CourseInfoJson> onSelected,
  }) : preview = table,
       onCourseSelected = onSelected,
       onBeforeSemesterChange = null;

  final CourseTableJson? preview;

  final ValueChanged<CourseInfoJson>? onCourseSelected;
  final Future<void> Function()? onBeforeSemesterChange;

  @override
  State<CourseTablePage> createState() => _CourseTablePageState();
}

class _CourseTablePageState extends State<CourseTablePage> {
  final TextEditingController _studentIdControl = TextEditingController();
  final FocusNode _studentFocus = FocusNode();
  final ScrollController _desktopSemesterScrollController = ScrollController();
  final GlobalKey _key = GlobalKey();
  bool isLoading = true;
  CourseTableJson? courseTableData;
  static double dayHeight = 25;
  static double studentIdHeight = 40;
  static double courseHeight = 60;
  static double sectionWidth = 20;
  static int courseTableWithAlpha = 0x44;
  static int showCourseTableNum = 9;
  CourseTableControl courseTableControl = CourseTableControl();
  bool favorite = false;
  bool loadCourseNotice = true;
  bool _desktopSemesterListLoading = false;
  bool _desktopRefreshing = false;
  String? _desktopSemesterListStudentId;

  @override
  void initState() {
    super.initState();
    if (widget.preview case final table?) {
      courseTableControl.set(table);
      return;
    }
    _studentIdControl.text = " ";
    Future.microtask(() => _loadLocalSettings());
  }

  void getCourseNotice() async {
    setState(() {
      loadCourseNotice = false;
    });
    if (!LocalStorage.instance.getOtherSetting().checkIPlusNew) {
      return;
    }
    if (!LocalStorage.instance.getFirstUse(LocalStorage.courseNotice, timeOut: 15 * 60)) {
      return;
    }
    if (LocalStorage.instance.getAccount() != LocalStorage.instance.getCourseSetting().info.studentId) {
      //只有顯示自己的課表時才會檢查新公告
      return;
    }
    setState(() {
      loadCourseNotice = true;
    });

    TaskFlow taskFlow = TaskFlow();
    var task = IPlusSubscribeNoticeTask();
    task.openLoadingDialog = false;
    taskFlow.addTask(task);
    if (await taskFlow.start()) {
      final List<String> v = task.result ?? <String>[];
      final List<String> value = <String>[];
      for (int i = 0; i < v.length; i++) {
        String courseName = v[i];
        final courseInfo = courseTableData?.getCourseInfoByCourseName(courseName);
        if (courseInfo != null) {
          value.add(courseName);
        }
      }
      if (value.isNotEmpty) {
        Get.dialog(
          AlertDialog(
            title: Text(R.current.findNewMessage),
            content: SizedBox(
              width: double.minPositive,
              child: ListView.builder(
                itemCount: value.length,
                shrinkWrap: true, //使清單最小化
                itemBuilder: (BuildContext context, int index) {
                  return TextButton(
                    child: Text(value[index]),
                    onPressed: () {
                      String courseName = value[index];
                      final courseInfo = courseTableData?.getCourseInfoByCourseName(courseName);
                      if (courseInfo != null) {
                        _showCourseDetail(courseInfo);
                      } else {
                        MyToast.show(R.current.noSupport);
                        Get.back();
                      }
                    },
                  );
                },
              ),
            ),
            actions: <Widget>[
              TextButton(
                child: Text(R.current.sure),
                onPressed: () {
                  Get.back();
                },
              ),
            ],
          ),
          barrierDismissible: true,
        );
      }
    }
    LocalStorage.instance.setAlreadyUse(LocalStorage.courseNotice);
    setState(() {
      loadCourseNotice = false;
    });
  }

  @override
  void setState(fn) {
    if (mounted) {
      super.setState(fn);
    }
  }

  @override
  void dispose() {
    _desktopSemesterScrollController.dispose();
    _studentFocus.dispose();
    _studentIdControl.dispose();
    super.dispose();
  }

  void _loadLocalSettings() {
    final renderObject = _key.currentContext?.findRenderObject();
    if (renderObject != null) {
      courseHeight = (renderObject.semanticBounds.size.height - studentIdHeight - dayHeight) / showCourseTableNum;
    }
    final courseTable = LocalStorage.instance.getCourseSetting().info;
    if (courseTable.isEmpty) {
      _getCourseTable(studentId: courseTable.studentId, semesterSetting: courseTable.courseSemester);
    } else {
      _showCourseTable(courseTable);
    }
  }

  Future<void> _selectCourseTable() async {
    final studentId = await RouteUtils.toCourseTableSelectPage(onDeleted: _handleImportedCourseTableDeleted);
    if (!mounted || studentId == null || studentId.trim().isEmpty) return;

    final normalized = studentId.trim();
    final imported = LocalStorage.instance.getImportedCourseTableSharePerson(normalized);
    if (imported != null) {
      final semesters = imported.semesterList;
      if (semesters.isEmpty) return;
      LocalStorage.instance.setSemesterJsonList(semesters);
      _getCourseTable(studentId: normalized, semesterSetting: semesters.first);
      return;
    }

    _getCourseTable(studentId: normalized);
  }

  Future<void> _handleImportedCourseTableDeleted(String studentId) async {
    final normalized = studentId.trim();
    if (normalized.isEmpty || courseTableData?.studentId.trim() != normalized) return;

    final storage = LocalStorage.instance;
    final account = storage.getAccount().trim();
    final ownCourseTables = storage.getCourseTableList().where((table) => table.studentId.trim() == account).toList()
      ..sort((a, b) {
        final year = (int.tryParse(b.courseSemester.year) ?? -1).compareTo(int.tryParse(a.courseSemester.year) ?? -1);
        if (year != 0) return year;
        return (int.tryParse(b.courseSemester.semester) ?? -1).compareTo(int.tryParse(a.courseSemester.semester) ?? -1);
      });

    storage.clearSemesterJsonList();
    _desktopSemesterListStudentId = null;

    if (ownCourseTables.isEmpty) {
      _getCourseTable(studentId: account);
      return;
    }

    final ownCourseTable = ownCourseTables.first;
    storage.getCourseSetting().info = ownCourseTable;
    await storage.saveCourseSetting();
    if (!mounted) return;
    _showCourseTable(ownCourseTable, checkCourseNotice: false);
  }

  Future<void> _getSemesterList(String studentId) async {
    final storage = LocalStorage.instance;
    final imported = storage.getImportedCourseTableSharePerson(studentId);
    if (imported != null) {
      storage.setSemesterJsonList(imported.semesterList);
      return;
    }

    final taskFlow = TaskFlow();
    final task = CourseSemesterTask(studentId)..openLoadingDialog = !_isDesktop;
    taskFlow.addTask(task);
    if (await taskFlow.start()) {
      final result = task.result;
      if (result != null) {
        storage.setSemesterJsonList(result);
      }
    }
  }

  Future<void> _refreshDesktopSemesterList(String studentId) async {
    final normalizedStudentId = studentId.trim();
    if (!_isDesktop || normalizedStudentId.isEmpty || _desktopSemesterListLoading) return;
    if (_desktopSemesterListStudentId == normalizedStudentId) return;

    final imported = LocalStorage.instance.getImportedCourseTableSharePerson(normalizedStudentId);
    if (imported != null) {
      LocalStorage.instance.setSemesterJsonList(imported.semesterList);
      _desktopSemesterListStudentId = normalizedStudentId;
      if (mounted) setState(() {});
      return;
    }
    if (normalizedStudentId.length == 5) return;

    _desktopSemesterListLoading = true;
    if (mounted) setState(() {});

    final taskFlow = TaskFlow();
    final task = CourseSemesterTask(normalizedStudentId)
      ..openLoadingDialog = false
      ..openErrorDialog = false;
    taskFlow.addTask(task);

    bool success = false;
    try {
      success = await taskFlow.start();
    } catch (_) {
      success = false;
    }

    final result = task.result;
    if (success && result != null && result.isNotEmpty) {
      LocalStorage.instance.setSemesterJsonList(result);
      _desktopSemesterListStudentId = normalizedStudentId;
    }

    _desktopSemesterListLoading = false;
    if (mounted) setState(() {});
  }

  void _getCourseTable({SemesterJson? semesterSetting, String? studentId, bool refresh = false}) async {
    await Future.delayed(const Duration(microseconds: 100)); //等待頁面刷新
    final userData = LocalStorage.instance.getUserData();
    var effectiveStudentId = studentId?.trim() ?? '';
    if (effectiveStudentId.isEmpty) effectiveStudentId = userData.account;

    if (_isDesktop && mounted) {
      setState(() => _desktopRefreshing = true);
    }

    try {
      if (courseTableData?.studentId != effectiveStudentId) {
        LocalStorage.instance.clearSemesterJsonList(); //需重設因為更換了studentId
        final imported = LocalStorage.instance.getImportedCourseTableSharePerson(effectiveStudentId);
        if (imported != null) LocalStorage.instance.setSemesterJsonList(imported.semesterList);
      }

      SemesterJson? semesterJson;
      if (semesterSetting == null || semesterSetting.semester.isEmpty || semesterSetting.year.isEmpty) {
        await _getSemesterList(effectiveStudentId);
        semesterJson = LocalStorage.instance.getSemesterJsonItem(0);
      } else {
        semesterJson = semesterSetting;
      }
      if (semesterJson == null) return;

      final storage = LocalStorage.instance;
      final imported = storage.getImportedCourseTableSharePerson(effectiveStudentId);
      CourseTableJson? courseTable;
      if (!refresh) {
        courseTable = imported != null
            ? storage.getImportedCourseTableCache(effectiveStudentId, semesterJson)
            : storage.getCourseTable(effectiveStudentId, semesterJson);
      }
      if (courseTable == null) {
        final taskFlow = TaskFlow();
        if (imported != null) {
          final task = SharedCourseTableTask(imported, semesterJson)..openLoadingDialog = !_isDesktop;
          taskFlow.addTask(task);
          if (await taskFlow.start()) courseTable = task.result;
        } else {
          final task = CourseTableTask(effectiveStudentId, semesterJson)..openLoadingDialog = !_isDesktop;
          taskFlow.addTask(task);
          if (await taskFlow.start()) courseTable = task.result;
        }
      }

      if (courseTable != null) {
        LocalStorage.instance.getCourseSetting().info = courseTable;
        await LocalStorage.instance.saveCourseSetting();
        _showCourseTable(courseTable);
      }
    } finally {
      if (_isDesktop && mounted) {
        setState(() => _desktopRefreshing = false);
      }
    }
  }

  Future<void> _changeSemester(SemesterJson semester) async {
    if (semester == courseTableData?.courseSemester) return;

    if (_isDesktop) {
      await widget.onBeforeSemesterChange?.call();
      if (!mounted) return;
    }

    _getCourseTable(semesterSetting: semester, studentId: _studentIdControl.text);
  }

  Widget _getSemesterItem(SemesterJson semester) {
    final semesterString = "${semester.year}-${semester.semester}";
    return TextButton(
      child: Text(semesterString),
      onPressed: () {
        Get.back();
        unawaited(_changeSemester(semester)); //取得課表
      },
    );
  }

  void _showSemesterList() async {
    _unFocusStudentInput();
    if (LocalStorage.instance.getSemesterList().isEmpty) {
      final taskFlow = TaskFlow();
      final task = CourseSemesterTask(_studentIdControl.text);
      taskFlow.addTask(task);
      if (await taskFlow.start()) {
        final result = task.result;
        if (result != null) {
          LocalStorage.instance.setSemesterJsonList(result);
        }
      }
    }

    final List<SemesterJson> semesterList = LocalStorage.instance.getSemesterList();

    if (semesterList.isEmpty) {
      return;
    }

    Get.dialog(
      AlertDialog(
        content: SizedBox(
          width: double.minPositive,
          child: ListView.builder(
            itemCount: semesterList.length,
            shrinkWrap: true,
            itemBuilder: (context, index) => _getSemesterItem(semesterList[index]),
          ),
        ),
      ),
      barrierDismissible: true,
    );
  }

  void _onPopupMenuSelect(int value) {
    switch (value) {
      case 0:
        final setting = LocalStorage.instance.getOtherSetting();
        setState(() {
          setting.useConnectedCourseTableLayout = !setting.useConnectedCourseTableLayout;
        });
        LocalStorage.instance.saveOtherSetting();
        break;
      case 1:
        final credit = courseTableData?.getTotalCredit().toString();
        if (credit != null) {
          MyToast.show(sprintf("%s:%s", [R.current.credit, credit]));
        }
        break;
      case 2:
        _loadFavorite();
        break;
      case 3:
        screenshot();
        break;
      default:
        break;
    }
  }

  void _setFavorite(bool like) {
    final courseTable = courseTableData;
    if (courseTable == null) return;
    if (like) {
      LocalStorage.instance.addCourseTable(courseTable);
    } else {
      LocalStorage.instance.removeCourseTable(courseTable);
    }
    LocalStorage.instance.saveCourseTableList();
  }

  void _loadFavorite() async {
    List<CourseTableJson> value = LocalStorage.instance.getCourseTableList();
    if (value.isEmpty) {
      MyToast.show(R.current.noAnyFavorite);
      return;
    }
    Get.dialog(
      StatefulBuilder(
        builder: (BuildContext context, void Function(void Function()) setState) {
          return AlertDialog(
            content: SizedBox(
              width: double.minPositive,
              child: ListView.builder(
                itemCount: value.length,
                shrinkWrap: true, //使清單最小化
                itemBuilder: (BuildContext context, int index) {
                  return Slidable(
                    startActionPane: const ActionPane(motion: ScrollMotion(), children: []),
                    endActionPane: ActionPane(
                      motion: const ScrollMotion(),
                      children: [
                        SlidableAction(
                          label: R.current.delete,
                          foregroundColor: Colors.red,
                          icon: Icons.delete_forever,
                          onPressed: (_) {
                            LocalStorage.instance.removeCourseTable(value[index]);
                            value.removeAt(index);
                            LocalStorage.instance.saveCourseTableList().then((_) => setState(() {}));
                          },
                        ),
                      ],
                    ),
                    child: SizedBox(
                      height: 50,
                      child: TextButton(
                        child: Text(
                          sprintf("%s %s %s-%s", [
                            value[index].studentId,
                            value[index].studentName,
                            value[index].courseSemester.year,
                            value[index].courseSemester.semester,
                          ]),
                        ),
                        onPressed: () {
                          LocalStorage.instance.getCourseSetting().info = value[index]; //儲存課表
                          LocalStorage.instance.saveCourseSetting();
                          _showCourseTable(value[index]);
                          LocalStorage.instance.clearSemesterJsonList(); //須清除已儲存學期
                          Get.back();
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
          );
        },
      ),
      barrierDismissible: true,
    );
    setState(() {
      favorite = (LocalStorage.instance.getCourseTableList().contains(courseTableData));
    });
  }

  bool get _isDesktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  @override
  Widget build(BuildContext context) {
    if (widget.preview != null) {
      return SingleChildScrollView(child: Column(children: [_buildDay(), _buildConnectedCourseTable()]));
    }
    if (_isDesktop) return _buildDesktop(context);

    final semesterSetting = courseTableData?.courseSemester ?? SemesterJson();
    final semesterString = "${semesterSetting.year}-${semesterSetting.semester}";

    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        title: Text(R.current.titleCourse),
        actions: [
          (!isLoading && loadCourseNotice)
              ? Padding(
                  padding: const EdgeInsets.all(10),
                  child: CircularProgressIndicator(
                    backgroundColor: Theme.of(context).colorScheme.surface,
                    color: Theme.of(context).colorScheme.tertiary,
                    strokeWidth: 4,
                  ),
                )
              : const SizedBox.shrink(),
          (!isLoading && LocalStorage.instance.getAccount() != courseTableData?.studentId)
              ? Padding(
                  padding: const EdgeInsets.only(right: 20),
                  child: InkWell(
                    onTap: () {
                      setState(() => favorite = !favorite);
                      _setFavorite(favorite);
                    },
                    child: Icon(Icons.favorite, color: (favorite) ? Colors.pinkAccent : Colors.white),
                  ),
                )
              : const SizedBox.shrink(),
          if (!isLoading && courseTableData?.studentId.trim() == LocalStorage.instance.getAccount().trim())
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: IconButton(
                tooltip: R.current.courseShareTitle,
                onPressed: RouteUtils.toCourseTableSharePage,
                icon: const Icon(Icons.share_outlined),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 20),
            child: InkWell(
              onTap: () => _getCourseTable(
                semesterSetting: courseTableData?.courseSemester,
                studentId: _studentIdControl.text,
                refresh: true,
              ),
              child: const Icon(EvaIcons.refreshOutline),
            ),
          ),
          PopupMenuButton<int>(
            onSelected: _onPopupMenuSelect,
            itemBuilder: (context) => [
              PopupMenuItem(value: 0, child: Text(R.current.switchCourseTableLayout)),
              PopupMenuItem(value: 1, child: Text(R.current.searchCredit)),
              PopupMenuItem(value: 2, child: Text(R.current.loadFavorite)),
              if (Platform.isAndroid || Platform.isIOS)
                PopupMenuItem(value: 3, child: Text(R.current.setAsAndroidWeight)),
            ],
          ),
        ],
      ),
      body: Column(
        key: _key,
        children: [
          Container(
            height: studentIdHeight,
            color: Theme.of(context).colorScheme.surface,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Expanded(
                  child: TextButton(
                    onPressed: isLoading ? null : _selectCourseTable,
                    style: TextButton.styleFrom(
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.all(10),
                      foregroundColor: Theme.of(context).colorScheme.onSurface,
                    ),
                    child: Text(
                      _studentIdControl.text.trim().isEmpty
                          ? R.current.pleaseEnterStudentId
                          : _studentIdControl.text.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                TextButton(
                  child: Row(
                    children: [
                      Text(semesterString, textAlign: TextAlign.center),
                      const Padding(padding: EdgeInsets.all(5)),
                      const Icon(Icons.arrow_drop_down),
                    ],
                  ),
                  onPressed: () => _showSemesterList(),
                ),
              ],
            ),
          ),
          Expanded(child: _buildListViewWithScreenshot()),
        ],
      ),
    );
  }

  Widget _buildDesktop(BuildContext context) {
    final semester = courseTableData?.courseSemester ?? SemesterJson();
    final studentId = (courseTableData?.studentId ?? _studentIdControl.text).trim();
    final totalCredit = courseTableData?.getTotalCredit();
    final colorScheme = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final sectionCount = courseTableControl.getSectionIntList.length;
        if (!isLoading && sectionCount > 0) {
          final available = constraints.maxHeight - 64 - 58 - dayHeight;
          courseHeight = (available / sectionCount).clamp(44.0, 72.0).toDouble();
        }

        return Column(
          key: _key,
          children: [
            SizedBox(
              height: 64,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    Icon(Icons.badge_outlined, size: 18, color: colorScheme.onSurfaceVariant),
                    const SizedBox(width: 8),
                    Expanded(
                      child: InkWell(
                        onTap: isLoading || _desktopRefreshing ? null : _selectCourseTable,
                        borderRadius: BorderRadius.circular(8),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Text(
                            studentId.isEmpty ? R.current.pleaseEnterStudentId : studentId,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ),
                    if (totalCredit != null) ...[
                      Text(
                        '$totalCredit ${R.current.credit}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    if (!isLoading && studentId == LocalStorage.instance.getAccount().trim())
                      Tooltip(
                        message: R.current.courseShareTitle,
                        child: IconButton(
                          onPressed: _desktopRefreshing ? null : RouteUtils.toCourseTableSharePage,
                          icon: const Icon(Icons.share_outlined),
                        ),
                      ),
                    if (Platform.isMacOS)
                      IconButton(
                        tooltip: R.current.setAsAndroidWeight,
                        onPressed: isLoading || _desktopRefreshing || courseTableData == null ? null : screenshot,
                        icon: const Icon(Icons.widgets_outlined),
                      ),
                    Tooltip(
                      message: R.current.refresh,
                      child: IconButton(
                        onPressed: isLoading || _desktopRefreshing
                            ? null
                            : () => _getCourseTable(
                                semesterSetting: courseTableData?.courseSemester,
                                studentId: studentId,
                                refresh: true,
                              ),
                        icon: const Icon(EvaIcons.refreshOutline),
                      ),
                    ),
                    Tooltip(
                      message: R.current.switchCourseTableLayout,
                      child: IconButton(
                        onPressed: isLoading || _desktopRefreshing ? null : () => _onPopupMenuSelect(0),
                        icon: const Icon(Icons.view_week_outlined),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: colorScheme.outlineVariant.withValues(alpha: 0.5)),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(child: _buildListViewWithScreenshot()),
                  if (_desktopRefreshing && !isLoading)
                    const Positioned(top: 12, right: 12, child: _DesktopCourseLoadingBadge()),
                ],
              ),
            ),
            Divider(height: 1, color: colorScheme.outlineVariant.withValues(alpha: 0.45)),
            SizedBox(height: 57, child: _buildSemesterChips(semester)),
          ],
        );
      },
    );
  }

  Widget _buildSemesterChips(SemesterJson selectedSemester) {
    final semesters = <SemesterJson>[];
    for (final semester in LocalStorage.instance.getSemesterList()) {
      if (!semesters.contains(semester)) semesters.add(semester);
    }
    if (!selectedSemester.isEmpty && !semesters.contains(selectedSemester)) {
      semesters.insert(0, selectedSemester);
    }

    return Scrollbar(
      controller: _desktopSemesterScrollController,
      thumbVisibility: true,
      interactive: true,
      scrollbarOrientation: ScrollbarOrientation.bottom,
      child: SingleChildScrollView(
        controller: _desktopSemesterScrollController,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_desktopSemesterListLoading) ...[
              const SizedBox(
                width: 18,
                height: 18,
                child: RepaintBoundary(child: CircularProgressIndicator(strokeWidth: 2)),
              ),
              const SizedBox(width: 12),
            ],
            for (final semester in semesters) ...[
              _SemesterChip(
                label: "${semester.year}-${semester.semester}",
                selected: semester == selectedSemester,
                onPressed: () => unawaited(_changeSemester(semester)),
              ),
              const SizedBox(width: 8),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCourseGridContent() => (isLoading)
      ? Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.start,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: SizedBox(
                    height: courseHeight * showCourseTableNum,
                    child: _isDesktop
                        ? const Center(child: _DesktopCourseLoadingBadge())
                        : const Center(child: CircularProgressIndicator()),
                  ),
                ),
              ],
            ),
          ],
        )
      : LocalStorage.instance.getOtherSetting().useConnectedCourseTableLayout
      ? Column(children: [_buildDay(), _buildConnectedCourseTable()])
      : Column(
          children: List.generate(1 + courseTableControl.getSectionIntList.length, (index) {
            final widget = (index == 0) ? _buildDay() : _buildCourseTable(index - 1);
            return AnimationConfiguration.staggeredList(
              position: index,
              duration: const Duration(milliseconds: 375),
              child: ScaleAnimation(child: FadeInAnimation(child: widget)),
            );
          }),
        );

  final GlobalKey<OverRepaintBoundaryState> overRepaintKey = GlobalKey();

  Widget _buildListViewWithScreenshot() => SingleChildScrollView(
    child: OverRepaintBoundary(
      key: overRepaintKey,
      child: RepaintBoundary(child: _buildCourseGridContent()),
    ),
  );

  Widget _buildDay() {
    final List<Widget> widgetList = [];
    widgetList.add(Container(width: sectionWidth));
    for (final i in courseTableControl.getDayIntList) {
      widgetList.add(Expanded(child: Text(courseTableControl.getDayString(i), textAlign: TextAlign.center)));
    }
    return Container(
      color: Theme.of(context).colorScheme.surface.withAlpha(courseTableWithAlpha),
      height: dayHeight,
      child: Row(children: widgetList),
    );
  }

  Widget _buildCourseTable(int index) {
    final section = courseTableControl.getSectionIntList[index];
    final color = index % 2 == 1
        ? Theme.of(context).colorScheme.surface
        : Theme.of(context).colorScheme.surfaceContainerHighest.withAlpha(courseTableWithAlpha);
    final List<Widget> widgetList = [];
    widgetList.add(
      Container(
        width: sectionWidth,
        alignment: Alignment.center,
        child: Text(courseTableControl.getSectionString(section), textAlign: TextAlign.center),
      ),
    );

    final isDarkMode = Get.isDarkMode;

    for (final day in courseTableControl.getDayIntList) {
      final courseInfo = courseTableControl.getCourseInfo(day, section) ?? CourseInfoJson();
      final color = courseTableControl.getCourseInfoColor(day, section);
      widgetList.add(
        Expanded(
          child: (courseInfo.isEmpty)
              ? const SizedBox.shrink()
              : Card(
                  elevation: 0,
                  margin: const EdgeInsets.all(2),
                  child: Container(
                    decoration: BoxDecoration(borderRadius: const BorderRadius.all(Radius.circular(5)), color: color),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: const BorderRadius.all(Radius.circular(5)),
                        highlightColor: isDarkMode ? Colors.white : Colors.black12,
                        onTap: () => widget.onCourseSelected != null
                            ? _showCourseDetail(courseInfo)
                            : showCourseDetailDialog(day, section, courseInfo),
                        child: Stack(
                          children: [
                            Align(
                              alignment: Alignment.center,
                              child: Padding(
                                padding: const EdgeInsets.all(2),
                                child: AutoSizeText(
                                  courseInfo.main.course.name,
                                  style: const TextStyle(
                                    color: Colors.black,
                                    fontSize: 14,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  minFontSize: 6,
                                  maxLines: 3,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      );
    }
    return Container(
      color: color,
      height: courseHeight,
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: widgetList),
    );
  }

  Widget _buildConnectedCourseTable() {
    final sections = courseTableControl.getSectionIntList;
    final days = courseTableControl.getDayIntList;
    final totalHeight = sections.length * courseHeight;

    return LayoutBuilder(
      builder: (context, constraints) {
        if (days.isEmpty || sections.isEmpty) {
          return const SizedBox.shrink();
        }

        final dayWidth = (constraints.maxWidth - sectionWidth) / days.length;
        final children = <Widget>[];

        for (var rowIndex = 0; rowIndex < sections.length; rowIndex++) {
          final rowColor = rowIndex % 2 == 1
              ? Theme.of(context).colorScheme.surface
              : Theme.of(context).colorScheme.surfaceContainerHighest.withAlpha(courseTableWithAlpha);

          children.add(
            Positioned(
              left: 0,
              right: 0,
              top: rowIndex * courseHeight,
              height: courseHeight,
              child: ColoredBox(color: rowColor),
            ),
          );
          children.add(
            Positioned(
              left: 0,
              top: rowIndex * courseHeight,
              width: sectionWidth,
              height: courseHeight,
              child: Center(
                child: Text(courseTableControl.getSectionString(sections[rowIndex]), textAlign: TextAlign.center),
              ),
            ),
          );
        }

        for (var dayIndex = 0; dayIndex < days.length; dayIndex++) {
          final day = days[dayIndex];
          var rowIndex = 0;

          while (rowIndex < sections.length) {
            final firstSection = sections[rowIndex];
            final courseInfo = courseTableControl.getCourseInfo(day, firstSection);
            if (courseInfo == null || courseInfo.isEmpty) {
              rowIndex++;
              continue;
            }

            var endRow = rowIndex + 1;
            while (endRow < sections.length) {
              final previousSection = sections[endRow - 1];
              final nextSection = sections[endRow];

              // A hidden period still represents a real time gap. Only merge
              // truly adjacent periods from the original section sequence.
              if (nextSection != previousSection + 1) break;

              final nextCourseInfo = courseTableControl.getCourseInfo(day, nextSection);
              if (!_isSameConnectedCourse(courseInfo, nextCourseInfo)) break;
              endRow++;
            }

            final blockSections = sections.sublist(rowIndex, endRow);
            children.add(
              Positioned(
                left: sectionWidth + dayIndex * dayWidth + 2,
                top: rowIndex * courseHeight + 2,
                width: dayWidth - 5,
                height: (endRow - rowIndex) * courseHeight - (days.length > 5 ? 5 : 6),
                child: AnimationConfiguration.staggeredList(
                  position: dayIndex,
                  duration: const Duration(milliseconds: 375),
                  child: ScaleAnimation(
                    child: FadeInAnimation(child: _buildConnectedCourseCard(day, blockSections, courseInfo)),
                  ),
                ),
              ),
            );

            rowIndex = endRow;
          }
        }

        return SizedBox(
          height: totalHeight,
          child: Stack(children: children),
        );
      },
    );
  }

  bool _isSameConnectedCourse(CourseInfoJson courseInfo, CourseInfoJson? other) {
    if (other == null || other.isEmpty) return false;

    final course = courseInfo.main.course;
    final otherCourse = other.main.course;
    final courseId = course.id.trim();
    final otherCourseId = otherCourse.id.trim();

    if (courseId.isNotEmpty && otherCourseId.isNotEmpty) {
      return courseId == otherCourseId;
    }

    return course.name.trim().isNotEmpty && course.name.trim() == otherCourse.name.trim();
  }

  Widget _buildConnectedCourseCard(int day, List<int> sections, CourseInfoJson courseInfo) {
    final color = courseTableControl.getCourseInfoColor(day, sections.first);
    final isDarkMode = Get.isDarkMode;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      child: Container(
        decoration: BoxDecoration(borderRadius: const BorderRadius.all(Radius.circular(5)), color: color),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: const BorderRadius.all(Radius.circular(5)),
            highlightColor: isDarkMode ? Colors.white : Colors.black12,
            onTap: () => _showCourseDetail(courseInfo),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: AutoSizeText(
                      courseInfo.main.course.name,
                      style: const TextStyle(
                        color: Colors.black,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        overflow: TextOverflow.ellipsis,
                      ),
                      minFontSize: 6,
                      maxLines: 3,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 2),
                  ValueListenableBuilder<int>(
                    valueListenable: CourseClassroomResolutionTask.classroomRevision,
                    builder: (context, revision, child) {
                      final classroom = _connectedClassroomLabel(day, sections, courseInfo);
                      if (classroom.isEmpty) return const SizedBox.shrink();

                      return AutoSizeText(
                        classroom,
                        style: const TextStyle(color: Colors.black54, fontSize: 10, overflow: TextOverflow.ellipsis),
                        minFontSize: 7,
                        maxLines: 1,
                        textAlign: TextAlign.center,
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _connectedClassroomLabel(int day, List<int> sections, CourseInfoJson courseInfo) {
    final table = courseTableData;
    final resolved = <String>[];

    if (table != null) {
      for (final section in sections) {
        final classroom = LocalStorage.instance.getResolvedCourseClassroom(
          table.courseSemester,
          courseInfo.main,
          Day.values[day],
          SectionNumber.values[section],
        );
        if (classroom != null && classroom.trim().isNotEmpty && !resolved.contains(classroom.trim())) {
          resolved.add(classroom.trim());
        }
      }
    }

    if (resolved.isNotEmpty) {
      return resolved.join(' / ');
    }

    return courseInfo.main.getClassroomName().trim();
  }

  //顯示課程對話框
  void showCourseDetailDialog(int day, int section, CourseInfoJson courseInfo) {
    _unFocusStudentInput();
    final course = courseInfo.main.course;
    final table = courseTableData;
    final resolvedClassroom = table == null
        ? null
        : LocalStorage.instance.getResolvedCourseClassroom(
            table.courseSemester,
            courseInfo.main,
            Day.values[day],
            SectionNumber.values[section],
          );
    final classroomName = resolvedClassroom ?? courseInfo.main.getClassroomName();
    if (kDebugMode) {
      final debugLine =
          '[CLRDBG] toast id=${course.id} href=${course.href} '
          'slot=${Day.values[day].name}/${SectionNumber.values[section].name} '
          'rooms=${courseInfo.main.classroom.map((room) => '${room.name}|${room.href}').join(' || ')} '
          'resolved=${resolvedClassroom ?? '<fallback>'} display=$classroomName';
      debugPrint(debugLine);
      Log.d(debugLine);
    }
    final teacherName = courseInfo.main.getTeacherName();
    final studentId = LocalStorage.instance.getCourseSetting().info.studentId;
    setState(() {
      _studentIdControl.text = studentId;
    });
    Get.dialog(
      AlertDialog(
        contentPadding: const EdgeInsets.fromLTRB(24.0, 20.0, 10.0, 10.0),
        title: Text(course.name),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              child: Text(sprintf("%s : %s", [R.current.courseId, course.id])),
              onLongPress: () async {
                course.id = await _showEditDialog(course.id);
                await LocalStorage.instance.saveOtherSetting();
                setState(() {});
              },
            ),
            Text(sprintf("%s : %s", [R.current.time, courseTableControl.getTimeString(section)])),
            Text(sprintf("%s : %s", [R.current.location, classroomName])),
            Text(sprintf("%s : %s", [R.current.instructor, teacherName])),
          ],
        ),
        actions: courseInfo.main.course.id.isNotEmpty
            ? [
                TextButton.icon(
                  onPressed: () => _showCourseDetail(courseInfo),
                  icon: const Icon(Icons.add_outlined),
                  label: Text(R.current.details),
                ),
              ]
            : [const SizedBox.shrink()],
      ),
      barrierDismissible: true,
    );
  }

  Future<String> _showEditDialog(String value) async {
    final TextEditingController controller = TextEditingController();
    controller.text = value;
    final v = await Get.dialog<String>(
      AlertDialog(
        contentPadding: const EdgeInsets.all(16.0),
        title: Text(R.current.edit),
        content: Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                autofocus: true,
                decoration: InputDecoration(hintText: value),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            child: Text(R.current.cancel),
            onPressed: () {
              Get.back(result: null);
            },
          ),
          TextButton(
            child: Text(R.current.sure),
            onPressed: () {
              Get.back<String>(result: controller.text);
            },
          ),
        ],
      ),
      barrierDismissible: true,
    );
    return v ?? value;
  }

  void _showCourseDetail(CourseInfoJson courseInfo) {
    final course = courseInfo.main.course;
    if (_isDesktop && course.id.trim().isEmpty) {
      MyToast.show(course.name + R.current.noSupport);
      return;
    }

    final callback = widget.onCourseSelected;
    if (callback != null) {
      callback(courseInfo);
      return;
    }

    Get.back();
    final studentId = LocalStorage.instance.getCourseSetting().info.studentId;
    if (course.id.isEmpty) {
      MyToast.show(course.name + R.current.noSupport);
    } else {
      RouteUtils.toISchoolPage(studentId, courseInfo).then((value) {
        if (value != null) {
          final semesterSetting = LocalStorage.instance.getCourseSetting().info.courseSemester;
          _getCourseTable(semesterSetting: semesterSetting, studentId: value);
        }
      });
    }
  }

  void _unFocusStudentInput() {
    FocusScope.of(context).requestFocus(FocusNode()); //失焦使鍵盤關閉
    _studentFocus.unfocus();
  }

  void _showCourseTable(CourseTableJson courseTable, {bool checkCourseNotice = true}) async {
    if (!_isDesktop && checkCourseNotice) {
      getCourseNotice(); // Desktop intentionally omits IPlus announcement checks.
    }
    courseTableData = courseTable;
    _studentIdControl.text = courseTable.studentId;
    if (_isDesktop) {
      unawaited(_refreshDesktopSemesterList(courseTable.studentId));
    }
    _unFocusStudentInput();
    setState(() {
      isLoading = true;
    });
    courseTableControl.set(courseTable); //設定課表顯示狀態
    if (kDebugMode) {
      final classroomDebugLine =
          '[CLRDBG] table shown student=${courseTable.studentId} '
          'semester=${courseTable.courseSemester.year}-${courseTable.courseSemester.semester}';
      debugPrint(classroomDebugLine);
      Log.d(classroomDebugLine);
    }
    CourseClassroomResolutionTask.refreshInBackground(courseTable);
    await Future.delayed(const Duration(milliseconds: 50));
    setState(() {
      isLoading = false;
    });
    favorite = (LocalStorage.instance.getCourseTable(courseTable.studentId, courseTable.courseSemester) != null);
    if (favorite) {
      LocalStorage.instance.addCourseTable(courseTable);
    }
  }

  static const platform = MethodChannel(AppConfig.methodChannelName);

  Future<void> screenshot() async {
    final originHeight = courseHeight;
    final renderObject = _key.currentContext?.findRenderObject();
    final boundaryObject = overRepaintKey.currentContext?.findRenderObject();
    if (renderObject == null || boundaryObject is! RenderRepaintBoundary) return;
    final height = renderObject.semanticBounds.size.height - studentIdHeight - dayHeight;
    final boundary = boundaryObject;
    if (Platform.isMacOS) {
      try {
        await _saveWidget(await boundary.toImage(pixelRatio: 2));
      } catch (error, stack) {
        Log.eWithStack(error, stack);
        MyToast.show(R.current.settingCompleteWithError);
      }
      return;
    }

    setState(() => courseHeight = height / courseTableControl.getSectionIntList.length);

    await Future.delayed(const Duration(milliseconds: 100));
    setState(() => isLoading = true);

    final image = await boundary.toImage(pixelRatio: 2);

    setState(() {
      courseHeight = originHeight;
      isLoading = false;
    });

    await _saveWidget(image);
  }

  Future<void> _saveWidget(ui.Image image) async {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png).whenComplete(image.dispose);
    if (byteData == null) return;
    final pngBytes = byteData.buffer.asUint8List();
    if (Platform.isAndroid) {
      final directory = await getApplicationSupportDirectory();
      await File('${directory.path}/course_widget.png').writeAsBytes(pngBytes);
    }

    final result = await platform.invokeMethod<bool>(
      'update_home_screen_weight',
      Platform.isIOS || Platform.isMacOS ? {'png': pngBytes, 'lessons': courseTableControl.widgetLessons()} : null,
    );

    Log.d("complete $result");

    if (result == true) {
      MyToast.show(R.current.settingComplete);
    } else {
      MyToast.show(R.current.settingCompleteWithError);
    }
  }
}

class _DesktopCourseLoadingBadge extends StatelessWidget {
  const _DesktopCourseLoadingBadge();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant.withValues(alpha: 0.55)),
      ),
      child: const SizedBox(
        width: 42,
        height: 42,
        child: Padding(
          padding: EdgeInsets.all(11),
          child: RepaintBoundary(child: CircularProgressIndicator(strokeWidth: 2.2)),
        ),
      ),
    );
  }
}

class _SemesterChip extends StatelessWidget {
  const _SemesterChip({required this.label, required this.selected, required this.onPressed});

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: selected ? colorScheme.primaryContainer : colorScheme.surface.withValues(alpha: 0.7),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onPressed,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colorScheme.outlineVariant.withValues(alpha: 0.7)),
          ),
          child: Text(label, style: TextStyle(fontWeight: selected ? FontWeight.w800 : FontWeight.w600)),
        ),
      ),
    );
  }
}
