import 'dart:convert';
import 'dart:io';

import 'package:qaq_app/src/r.dart';
import 'package:qaq_app/src/util/feedback_form_util.dart';
import 'package:qaq_app/src/util/language_util.dart';

enum UploadDebugPage {
  feedback,
  local;

  String get title => switch (this) {
    feedback => R.current.feedbackUploadTest,
    local => R.current.localUploadHtmlTest,
  };

  Future<Uri> buildUrl() => switch (this) {
    feedback => FeedbackFormUtil.buildUrl(),
    local => _writeLocalUploadDebugHtml(),
  };

  Future<Uri> _writeLocalUploadDebugHtml() async {
    final directory = await Directory.systemTemp.createTemp('qaq_upload_debug_');
    final file = File('${directory.path}/index.html');
    await file.writeAsString(_localUploadDebugHtml);
    return file.uri;
  }

  String get _localUploadDebugHtml {
    const htmlEscape = HtmlEscape();
    final htmlLanguage = LanguageUtil.getLangIndex() == LangEnum.en ? 'en' : 'zh-Hant';
    final noFileSelected = jsonEncode(R.current.noFileSelected);
    return '''<!doctype html>
<html lang="$htmlLanguage">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>${htmlEscape.convert(R.current.localUploadDebugHeading)}</title>
  <style>
    body { font-family: system-ui, sans-serif; padding: 24px; line-height: 1.5; }
    label { display: block; margin: 18px 0 8px; font-weight: 700; }
    input { display: block; margin: 8px 0 16px; }
    pre { white-space: pre-wrap; padding: 12px; border: 1px solid #bbb; border-radius: 8px; }
    .hint { color: #555; }
  </style>
</head>
<body>
  <h1>${htmlEscape.convert(R.current.localUploadDebugHeading)}</h1>
  <p class="hint">${htmlEscape.convert(R.current.localUploadDebugHint)}</p>

  <label for="single">${htmlEscape.convert(R.current.singleFile)}</label>
  <input id="single" type="file">

  <label for="multiple">${htmlEscape.convert(R.current.multipleFiles)}</label>
  <input id="multiple" type="file" multiple>

  <label for="image">${htmlEscape.convert(R.current.imageFile)}</label>
  <input id="image" type="file" accept="image/*">

  <h2>${htmlEscape.convert(R.current.selectedFiles)}</h2>
  <pre id="result">${htmlEscape.convert(R.current.noFileSelected)}</pre>

  <script>
    const result = document.getElementById('result');
    const noFileSelected = $noFileSelected;
    for (const input of document.querySelectorAll('input[type=file]')) {
      input.addEventListener('change', () => {
        const names = Array.from(input.files || []).map((file) => file.name + ' (' + file.size + ' bytes)');
        result.textContent = input.id + ':\\n' + (names.length ? names.join('\\n') : noFileSelected);
      });
    }
  </script>
</body>
</html>''';
  }
}
