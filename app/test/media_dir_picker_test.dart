import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_sniffing/features/settings/media_dir_picker.dart';
import 'package:video_sniffing/features/settings/media_directory_picker.dart';

class _DirectoryPlatform extends FilePickerPlatform {
  Uri? result;
  PlatformException? error;

  @override
  Future<Uri?> pickDirectory({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    if (error != null) throw error!;
    return result;
  }
}

void main() {
  group('FilePickerMediaDirectoryPicker', () {
    const tree = 'content://com.android.externalstorage.documents/tree/';
    final picker = FilePickerMediaDirectoryPicker();
    late _DirectoryPlatform platform;

    setUp(() {
      final previous = FilePickerPlatform.instance;
      addTearDown(() => FilePickerPlatform.instance = previous);
      FilePickerPlatform.instance = platform = _DirectoryPlatform();
    });

    test(
      'extracts only the decoded folder name from file and tree URIs',
      () async {
        for (final uri in [
          Uri.directory('/Users/me/电影 1'),
          Uri.parse('${tree}primary%3A电影%201'),
          Uri.parse('${tree}ABCD-1234%3AMovies%2F电影%201'),
        ]) {
          platform.result = uri;
          expect(
            mediaDirNameFromPickerResult(await picker.pickDirectoryPath()),
            '电影 1',
          );
        }
      },
    );

    test('root, invalid paths and opaque IDs are not folder names', () async {
      for (final uri in [
        '${tree}primary%3A',
        '${tree}primary%3AMovies%2F..',
        'content://other.documents/tree/123',
      ]) {
        platform.result = Uri.parse(uri);
        final path = await picker.pickDirectoryPath();
        expect(path, isNotNull);
        expect(mediaDirNameFromPickerResult(path), isNull);
      }
    });

    test('cancel and platform failure leave the input untouched', () async {
      expect(await picker.pickDirectoryPath(), isNull);
      platform.error = PlatformException(code: 'unknown_path');
      expect(await picker.pickDirectoryPath(), isNull);
    });
  });

  test('mediaDirNameFromPickerResult extracts basename', () {
    expect(mediaDirNameFromPickerResult('/foo/bar/SniffVault'), 'SniffVault');
    expect(
      mediaDirNameFromPickerResult(r'C:\Users\me\SniffVault'),
      'SniffVault',
    );
    expect(mediaDirNameFromPickerResult('/foo/bar/SniffVault/'), 'SniffVault');
  });

  test('mediaDirNameFromPickerResult null or invalid returns null', () {
    expect(mediaDirNameFromPickerResult(null), isNull);
    expect(mediaDirNameFromPickerResult(''), isNull);
    expect(mediaDirNameFromPickerResult('/'), isNull);
    expect(mediaDirNameFromPickerResult('.'), isNull);
    expect(mediaDirNameFromPickerResult('C:/'), isNull);
    expect(mediaDirNameFromPickerResult('C:videos'), isNull);
    expect(mediaDirNameFromPickerResult('/tmp/..hidden'), isNull);
  });
}
