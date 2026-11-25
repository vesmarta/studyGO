import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

/// Turns uploaded course sources into plain text for the AI prompt.
class SourceTextExtractor {
  SourceTextExtractor._();

  static String extract(Uint8List bytes, String type) {
    try {
      return switch (type) {
        'pdf' => _pdf(bytes),
        'docx' => _docx(bytes),
        _ => '',
      };
    } catch (_) {
      return '';
    }
  }

  static String _pdf(Uint8List bytes) {
    final doc = PdfDocument(inputBytes: bytes);
    try {
      return PdfTextExtractor(doc).extractText().trim();
    } finally {
      doc.dispose();
    }
  }

  static String _docx(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final file = archive.files.firstWhere(
      (f) => f.name == 'word/document.xml',
    );
    final xml = utf8.decode(file.content as List<int>);
    return xml
        .replaceAll(RegExp(r'</w:p>'), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .trim();
  }
}
