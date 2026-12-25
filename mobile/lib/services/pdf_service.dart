import 'package:file_picker/file_picker.dart';

class PickedPdfFile {
  final String name;
  final String? path;

  const PickedPdfFile({required this.name, required this.path});
}

class PdfService {
  // Opens the device file picker and selects multiple PDFs.
  static Future<List<PickedPdfFile>> pickPdfs() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );

    return files
        .map((file) => PickedPdfFile(name: file.name, path: file.path))
        .toList();
  }
}
