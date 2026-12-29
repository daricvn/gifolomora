/// Source of an image selection.
enum ImageSource { files, folder }

const maxImageInputBytes = 32 * 1024 * 1024;

bool isSafeImageSegment(String value) =>
    value.isNotEmpty &&
    value != '.' &&
    value != '..' &&
    !value.contains(RegExp(r'[/\\:\x00]'));

/// Immutable reference to a selected image. [handle] is a local path or
/// provider URI; [segments] is the safe relative output path.
class ImageItem {
  ImageItem({
    required this.id,
    required this.handle,
    required List<String> segments,
  }) : segments = List.unmodifiable(segments) {
    if (segments.isEmpty || !segments.every(isSafeImageSegment)) {
      throw const FormatException('Invalid image path');
    }
  }

  final String id;
  final String handle;
  final List<String> segments;
  String get name => segments.last;
  String get relativePath => segments.join('/');
}

class ImageSelection {
  ImageSelection.files(List<ImageItem> items)
    : source = ImageSource.files,
      root = null,
      recursive = false,
      items = List.unmodifiable(items);

  ImageSelection.folder(
    String handle,
    List<ImageItem> items, {
    this.recursive = false,
  }) : source = ImageSource.folder,
       root = handle,
       items = List.unmodifiable(items);

  final ImageSource source;
  final String? root;
  final bool recursive;
  final List<ImageItem> items;
  bool get saveAs => source == ImageSource.files && items.length == 1;
}
