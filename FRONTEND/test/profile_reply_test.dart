import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo_shared/lesgo_shared.dart';

void main() {
  test('the user id is read from the reply the server really sends', () {
    expect(userIdFromProfile({'success': true, 'user': {'id': 7}}), 7);
    expect(userIdFromProfile({'success': true, 'data': {'id': 7}}), 7);
    expect(userIdFromProfile({'success': false}), isNull);
    expect(userIdFromProfile('<html>'), isNull);
  });
}
