/// The signed-in user's id in an `/auth/me` reply: `{"success": true, "user": {…}}`.
int? userIdFromProfile(Object? body) {
  if (body is! Map) return null;
  final user = body['user'] ?? body['data'];
  return user is Map ? int.tryParse('${user['id']}') : null;
}
