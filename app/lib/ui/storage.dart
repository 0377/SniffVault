import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'package:ffi/ffi.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'app_theme.dart';

typedef Volume = ({int total, int used});

Volume? _readVolume(String path) {
  if (Platform.isWindows) {
    final fn = DynamicLibrary.open('kernel32.dll')
        .lookupFunction<
          Int32 Function(
            Pointer<Utf16>,
            Pointer<Uint64>,
            Pointer<Uint64>,
            Pointer<Uint64>,
          ),
          int Function(
            Pointer<Utf16>,
            Pointer<Uint64>,
            Pointer<Uint64>,
            Pointer<Uint64>,
          )
        >('GetDiskFreeSpaceExW');
    return using((arena) {
      final total = arena<Uint64>(), free = arena<Uint64>();
      if (fn(path.toNativeUtf16(allocator: arena), nullptr, total, free) == 0 ||
          total.value == 0) {
        return null;
      }
      return (total: total.value, used: total.value - free.value);
    });
  }
  if (Platform.isMacOS) {
    final result = Process.runSync('/bin/df', ['-kP', path]);
    if (result.exitCode == 0) {
      final parts = result.stdout
          .toString()
          .trim()
          .split('\n')
          .last
          .split(RegExp(r'\s+'));
      final total = int.parse(parts[1]) * 1024;
      if (total > 0) {
        return (total: total, used: total - int.parse(parts[3]) * 1024);
      }
    }
  }
  return null;
}

final volumeProvider = FutureProvider<Volume?>((ref) async {
  if (!Platform.isWindows && !Platform.isMacOS) return null;
  try {
    final path = (await getApplicationSupportDirectory()).path;
    return await Isolate.run(() => _readVolume(path));
  } catch (_) {
    return null;
  }
});
String bytesLabel(int bytes) {
  final units = ['B', 'KB', 'MB', 'GB', 'TB'];
  double value = bytes.toDouble();
  int i = 0;
  while (value >= 1024 && i < 4) {
    value /= 1024;
    i++;
  }
  return '${value.toStringAsFixed(i < 3
      ? 0
      : value < 10
      ? 2
      : 1)} ${units[i]}';
}

class StorageMeter extends ConsumerWidget {
  const StorageMeter({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final result = ref.watch(volumeProvider);
    final v = result.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.storage_rounded, size: 17),
            SizedBox(width: 9),
            Text('本机存储', style: TextStyle(fontWeight: FontWeight.w600)),
          ],
        ),
        const SizedBox(height: 12),
        LinearProgressIndicator(
          value: v == null ? 0 : (v.used / v.total).clamp(0, 1),
          borderRadius: Cinema.button,
          minHeight: 5,
          backgroundColor: context.colors.surfaceContainerHighest,
        ),
        const SizedBox(height: 10),
        Text(
          v == null
              ? (result.isLoading ? '读取中…' : '容量暂不可用')
              : '${bytesLabel(v.used)} / ${bytesLabel(v.total)}',
          style: TextStyle(
            fontSize: 12,
            color: context.colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
