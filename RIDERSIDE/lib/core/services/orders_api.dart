import 'package:dio/dio.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lesgo_shared/lesgo_shared.dart' show IdempotentRequests;

import '../di/injection.dart';
import '../network/dio_client.dart';
import '../utils/app_logger.dart';

/// Order-related HTTP endpoints.
class OrdersApi {
  OrdersApi._();

  static Dio get _dio => getIt<DioClient>().dio;

  static final _bookings = IdempotentRequests();

  /// [mine] asks for only the rider's own orders (not the open pool) and
  /// follows every page, so older deliveries are not cut off.
  static Future<List<dynamic>> getOrders({
    String? status,
    int perPage = 30,
    bool mine = false,
  }) async {
    final params = <String, dynamic>{'per_page': perPage};
    if (status != null) params['status'] = status;
    if (mine) params['mine'] = 1;

    final orders = <dynamic>[];
    var page = 1;
    var lastPage = 1;
    do {
      final res = await _dio.get(
        '/v1/orders',
        queryParameters: {...params, if (mine) 'page': page},
      );
      orders.addAll((res.data['data'] as List<dynamic>?) ?? const []);
      final meta = res.data['meta'];
      lastPage = mine && meta is Map ? int.tryParse('${meta['last_page']}') ?? 1 : 1;
      page++;
    } while (page <= lastPage && page <= 10);
    return orders;
  }

  static Future<Map<String, dynamic>?> getOrderById(int orderId) async {
    try {
      final res = await _dio.get('/v1/orders/$orderId');
      final data = res.data;
      if (data is Map<String, dynamic>) {
        if (data.containsKey('data')) {
          return data['data'] as Map<String, dynamic>?;
        }
        return data;
      }
      return null;
    } catch (e) {
      AppLogger.error('Error fetching order by ID', e);
      return null;
    }
  }

  static Future<Map<String, dynamic>> updateOrderStatus(
    int orderId,
    String status, {
    String? cancelReason,
  }) async {
    final data = <String, dynamic>{'status': status};
    if (status == 'completed') {
      final order = await getOrderById(orderId);
      if (order == null) {
        throw Exception('Could not verify delivery proof. Please try again.');
      }
      final proofs = order['proof_images'];
      final hasUploadedProof =
          proofs is List &&
          proofs.any((proof) => proof is String && proof.trim().isNotEmpty);
      if (!hasUploadedProof) {
        throw Exception(
          'Upload at least one proof of delivery photo before completing this order.',
        );
      }
    }
    if (cancelReason != null && cancelReason.isNotEmpty) {
      data['cancel_reason'] = cancelReason;
    }
    final res = await _dio.patch('/v1/orders/$orderId/status', data: data);
    return res.data as Map<String, dynamic>;
  }

  static Future<Map<String, dynamic>> uploadProofImages(
    int orderId,
    List<String> imagePaths, {
    double? latitude,
    double? longitude,
    bool firstItemProof = false,
  }) async {
    final formData = FormData();

    if (latitude != null) {
      formData.fields.add(MapEntry('latitude', latitude.toString()));
    }
    if (longitude != null) {
      formData.fields.add(MapEntry('longitude', longitude.toString()));
    }
    if (firstItemProof) {
      formData.fields.add(const MapEntry('first_item_proof', '1'));
    }

    for (var i = 0; i < imagePaths.length; i++) {
      final file = await MultipartFile.fromFile(
        imagePaths[i],
        filename: 'proof_$i.jpg',
      );
      formData.files.add(MapEntry('images[]', file));
    }

    final res = await _dio.post(
      '/v1/orders/$orderId/upload-proof',
      data: formData,
    );
    return res.data as Map<String, dynamic>;
  }

  static Future<Map<String, dynamic>> uploadProofImagesWeb(
    int orderId,
    List<XFile> imageFiles, {
    double? latitude,
    double? longitude,
    bool firstItemProof = false,
  }) async {
    final formData = FormData();

    if (latitude != null) {
      formData.fields.add(MapEntry('latitude', latitude.toString()));
    }
    if (longitude != null) {
      formData.fields.add(MapEntry('longitude', longitude.toString()));
    }
    if (firstItemProof) {
      formData.fields.add(const MapEntry('first_item_proof', '1'));
    }

    for (var i = 0; i < imageFiles.length; i++) {
      final bytes = await imageFiles[i].readAsBytes();
      formData.files.add(
        MapEntry(
          'images[]',
          MultipartFile.fromBytes(bytes, filename: imageFiles[i].name),
        ),
      );
    }

    final res = await _dio.post(
      '/v1/orders/$orderId/upload-proof',
      data: formData,
    );
    return res.data as Map<String, dynamic>;
  }

  static Future<Map<String, dynamic>> createOrder(
    Map<String, dynamic> data,
  ) async {
    // Sending the same order again after a lost reply must not order twice.
    final res = await _bookings.run(
      data,
      (key) => _dio.post(
        '/v1/orders',
        data: data,
        options: Options(headers: {IdempotentRequests.header: key}),
      ),
      outcomeUnknown: (error) =>
          error is DioException && (error.response?.statusCode ?? 500) >= 500,
    );
    return res.data as Map<String, dynamic>;
  }

  static Future<void> submitOrderFeedback({
    required int orderId,
    required int rating,
    String? comment,
  }) async {
    await _dio.post(
      '/v1/orders/$orderId/feedback',
      data: {
        'rating': rating,
        if (comment != null && comment.isNotEmpty) 'comment': comment,
        'target': 'customer',
      },
    );
  }
}
