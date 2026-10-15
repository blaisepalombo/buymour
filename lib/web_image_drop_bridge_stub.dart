import 'dart:typed_data';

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

void listenForDroppedWebImages({
  required DroppedWebImageCallback onImageUrl,
  required DroppedWebFilesCallback onFiles,
  required WebDragActiveCallback onDragActive,
}) {}

void stopListeningForDroppedWebImages() {}
