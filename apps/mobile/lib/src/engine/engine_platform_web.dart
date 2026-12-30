bool fileExistsSync(String path) => false;

String? readFileAsStringSync(String path) => null;

void writeAtomicJsonSync(
  String path,
  Map<String, dynamic> snapshot,
  String tmpPath,
) {}

Future<void> writeAtomicJsonInBackground(
  String path,
  Map<String, dynamic> snapshot,
  String tmpPath,
) =>
    Future<void>.value();

Future<Map<String, dynamic>> defaultJsonHttpPost(
  Uri uri,
  Map<String, dynamic> body, {
  Map<String, String>? headers,
}) =>
    Future<Map<String, dynamic>>.error(
      UnsupportedError('Web preview does not support HTTP sync'),
    );
