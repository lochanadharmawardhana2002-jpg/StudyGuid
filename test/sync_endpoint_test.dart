import 'package:flutter_test/flutter_test.dart';
import 'package:studygrid/data/study_repository.dart';

void main() {
  const endpoint = StudyRepository.syncEndpoint;
  for (final prefix in ['', '/api', '/v1/study', '/my%20API']) {
    for (final slash in ['', '/']) {
      final root = 'https://example.com:8443$prefix';
      test('sync preserves $root$slash for collections and IDs', () {
        for (final kind in StudyRepository.kinds) {
          final base = '$root$slash';
          expect(endpoint(base, kind).toString(), '$root/$kind');
          expect(
            endpoint(base, kind, 'a/b #1').toString(),
            '$root/$kind/a%2Fb%20%231',
          );
        }
      });
    }
  }
  test('reject invalid servers and ambiguous IDs before sending', () {
    for (final url in ['file:///test', 'http://', 'invalid']) {
      expect(() => endpoint(url, 'notes'), throwsFormatException);
    }
    for (final id in ['', '.', '..']) {
      expect(
        () => endpoint('https://example.com/api', 'notes', id),
        throwsFormatException,
      );
    }
  });
}
