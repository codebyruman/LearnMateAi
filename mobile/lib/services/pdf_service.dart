
import 'package:file_picker/file_picker.dart';

class PdfService {
  // Opens the device file picker and selects multiple PDFs.
  static Future<List<PlatformFile>> pickPdfs() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );

    return files;
  }
}
