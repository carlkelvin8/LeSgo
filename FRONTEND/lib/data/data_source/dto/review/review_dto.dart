/// A customer's rating of a completed order, as the server sends it.
class ReviewDto {
  final int id;
  final int rating;
  final String? comment;
  final String createdAt;

  /// Null when the review is anonymous.
  final String? userName;
  final String? userPhoto;

  const ReviewDto({
    required this.id,
    required this.rating,
    required this.createdAt,
    this.comment,
    this.userName,
    this.userPhoto,
  });

  factory ReviewDto.fromJson(Map<String, dynamic> json) {
    final user = json['user'];
    return ReviewDto(
      id: (json['id'] as num).toInt(),
      rating: (json['overall_rating'] as num).toInt(),
      comment: json['review_comment'] as String?,
      createdAt: json['created_at'] as String,
      userName: user is Map ? user['name'] as String? : null,
      userPhoto: user is Map ? user['profile_photo_url'] as String? : null,
    );
  }
}
