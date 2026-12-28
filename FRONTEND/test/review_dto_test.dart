import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo/data/data_source/dto/review/reviews_response_dto.dart';

void main() {
  test('reviews are read in the format the server sends', () {
    final page = ReviewsResponseDto.fromJson({
      'success': true,
      'data': [
        {
          'id': 3,
          'user_id': 7,
          'order_id': 32,
          'driver_id': 13,
          'overall_rating': 4,
          'review_comment': 'Fast rider',
          'created_at': '2026-12-23T15:07:05.000000Z',
          'updated_at': '2026-12-23T15:07:05.000000Z',
          'user': {'id': 7, 'name': 'Maria', 'profile_photo_url': null},
        },
        {
          'id': 4,
          'user_id': null,
          'order_id': null,
          'overall_rating': 5,
          'review_comment': null,
          'created_at': '2026-12-23T15:07:05.000000Z',
          'updated_at': '2026-12-23T15:07:05.000000Z',
          'user': null,
        },
      ],
      'meta': {'total': 2},
    });

    expect(page.data.first.rating, 4);
    expect(page.data.first.comment, 'Fast rider');
    expect(page.data.first.userName, 'Maria');
    expect(page.data.last.rating, 5);
    expect(page.data.last.userName, isNull);
  });
}
