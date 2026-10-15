import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

typedef DroppedWebImageCallback = void Function(String imageUrl);
typedef DroppedWebFilesCallback = void Function(List<DroppedWebFile> files);
typedef WebDragActiveCallback = void Function(bool active);

class DroppedWebFile {
  const DroppedWebFile({
    required this.name,
    required this.mimeType,
    required this.bytes,
  });

  final String name;
  final String mimeType;
  final Uint8List bytes;
}

JSFunction? _dropListener;
JSFunction? _dragEnterListener;
JSFunction? _dragOverListener;
JSFunction? _dragLeaveListener;
DroppedWebImageCallback? _onImageUrl;
DroppedWebFilesCallback? _onFiles;
WebDragActiveCallback? _onDragActive;
Timer? _dragResetTimer;

void listenForDroppedWebImages({
  required DroppedWebImageCallback onImageUrl,
  required DroppedWebFilesCallback onFiles,
  required WebDragActiveCallback onDragActive,
}) {
  stopListeningForDroppedWebImages();
  _onImageUrl = onImageUrl;
  _onFiles = onFiles;
  _onDragActive = onDragActive;

  void markDragActive() {
    _dragResetTimer?.cancel();
    _onDragActive?.call(true);
    _dragResetTimer = Timer(
      const Duration(milliseconds: 250),
      () => _onDragActive?.call(false),
    );
  }

  _dragEnterListener = ((web.Event rawEvent) {
    rawEvent.preventDefault();
    markDragActive();
  }).toJS;
  _dragOverListener = ((web.Event rawEvent) {
    rawEvent.preventDefault();
    markDragActive();
  }).toJS;
  _dragLeaveListener = ((web.Event rawEvent) {
    rawEvent.preventDefault();
    _dragResetTimer?.cancel();
    _dragResetTimer = Timer(
      const Duration(milliseconds: 80),
      () => _onDragActive?.call(false),
    );
  }).toJS;
  _dropListener = ((web.Event rawEvent) {
    final event = rawEvent as web.DragEvent;
    event.preventDefault();
    event.stopPropagation();
    _dragResetTimer?.cancel();
    _onDragActive?.call(false);
    final transfer = event.dataTransfer;
    if (transfer == null) return;

    if (transfer.files.length > 0) {
      unawaited(_readFiles(transfer.files));
      return;
    }

    var imageUrl = '';
    final html = transfer.getData('text/html');
    if (html.isNotEmpty) {
      final parsed = web.DOMParser().parseFromString(html.toJS, 'text/html');
      final image = parsed.querySelector('img');
      imageUrl = image?.getAttribute('src') ?? '';
    }

    if (imageUrl.isEmpty) {
      imageUrl = transfer
          .getData('text/uri-list')
          .split(RegExp(r'\r?\n'))
          .map((line) => line.trim())
          .firstWhere(
            (line) => line.isNotEmpty && !line.startsWith('#'),
            orElse: () => '',
          );
    }

    if (imageUrl.isEmpty) {
      final plainText = transfer.getData('text/plain').trim();
      if (plainText.startsWith('https://') || plainText.startsWith('http://')) {
        imageUrl = plainText;
      }
    }

    if (imageUrl.startsWith('https://') || imageUrl.startsWith('http://')) {
      _onImageUrl?.call(imageUrl);
    }
  }).toJS;
  web.window.addEventListener('dragenter', _dragEnterListener, true.toJS);
  web.window.addEventListener('dragover', _dragOverListener, true.toJS);
  web.window.addEventListener('dragleave', _dragLeaveListener, true.toJS);
  web.window.addEventListener('drop', _dropListener, true.toJS);
}

Future<void> _readFiles(web.FileList fileList) async {
  final files = <DroppedWebFile>[];
  for (var index = 0; index < fileList.length; index++) {
    final file = fileList.item(index);
    if (file == null) continue;
    final reader = web.FileReader()..readAsArrayBuffer(file);
    await reader.onLoadEnd.first;
    final bytes = (reader.result as JSArrayBuffer?)?.toDart.asUint8List();
    if (bytes == null) continue;
    files.add(
      DroppedWebFile(name: file.name, mimeType: file.type, bytes: bytes),
    );
  }
  if (files.isNotEmpty) _onFiles?.call(files);
}

void stopListeningForDroppedWebImages() {
  _dragResetTimer?.cancel();
  _dragResetTimer = null;
  final dragEnterListener = _dragEnterListener;
  final dragOverListener = _dragOverListener;
  final dragLeaveListener = _dragLeaveListener;
  final listener = _dropListener;
  if (dragEnterListener != null) {
    web.window.removeEventListener('dragenter', dragEnterListener, true.toJS);
  }
  if (dragOverListener != null) {
    web.window.removeEventListener('dragover', dragOverListener, true.toJS);
  }
  if (dragLeaveListener != null) {
    web.window.removeEventListener('dragleave', dragLeaveListener, true.toJS);
  }
  if (listener != null) {
    web.window.removeEventListener('drop', listener, true.toJS);
  }
  _dragEnterListener = null;
  _dragOverListener = null;
  _dragLeaveListener = null;
  _dropListener = null;
  _onImageUrl = null;
  _onFiles = null;
  _onDragActive = null;
}
