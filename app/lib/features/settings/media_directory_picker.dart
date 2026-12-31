import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

abstract class MediaDirectoryPicker {
  Future<String?> pickDirectoryPath();
}

class FilePickerMediaDirectoryPicker implements MediaDirectoryPicker {
  @override
  Future<String?> pickDirectoryPath() async {
    final Uri? uri;
    try {
      uri = await FilePicker.pickDirectory();
    } on PlatformException {
      return null;
    }
    if (uri == null) return null;
    if (uri.isScheme('file')) return uri.toFilePath();

    // Android 外部存储的树 ID 形如 primary:Movies/影片，其他提供方的 ID 可能不含路径。
    if (uri.pathSegments case ['tree', final id]
        when uri.isScheme('content') &&
            uri.host == 'com.android.externalstorage.documents') {
      final separator = id.indexOf(':');
      if (separator > 0) return id.substring(separator + 1);
    }
    // 空路径触发“无法识别文件夹名称”，与取消选择区分。
    return '';
  }
}
