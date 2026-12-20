import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo/core/network/dio_client.dart';
import 'package:lesgo/data/data_source/address_remote_datasource.dart';
import 'package:lesgo/data/data_source/dto/address/create_address_request_dto.dart';

class _TestDioClient implements DioClient {
  _TestDioClient(this.dio);

  @override
  final Dio dio;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _storedAddress = {
  'id': 1,
  'user_id': 2,
  'address_line1': '123 Sample Street',
  'latitude': 18.6,
  'longitude': 121.0,
  'created_at': '2026-12-01T00:00:00Z',
  'updated_at': '2026-12-01T00:00:00Z',
};

AddressRemoteDataSource _respondWith(int status, Map<String, dynamic> body) {
  final dio = Dio();
  addTearDown(dio.close);
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (request, handler) {
        expect(request.path, '/v1/addresses');
        final response = Response(
          requestOptions: request,
          statusCode: status,
          data: body,
        );
        if (status < 400) {
          handler.resolve(response);
        } else {
          handler.reject(
            DioException.badResponse(
              statusCode: status,
              requestOptions: request,
              response: response,
            ),
          );
        }
      },
    ),
  );
  return AddressRemoteDataSource(_TestDioClient(dio));
}

void main() {
  final request = CreateAddressRequestDto(
    label: 'Home',
    contactName: 'Test Customer',
    contactPhone: '09000000000',
    addressLine1: '123 Sample Street',
    latitude: 18.6,
    longitude: 121.0,
  );

  test('loads addresses with and without optional fields', () async {
    final source = _respondWith(200, {
      'success': true,
      'data': [
        {
          ..._storedAddress,
          'label': null,
          'country': null,
          'is_default': false,
        },
        {
          ..._storedAddress,
          'id': 2,
          'label': 'Work',
          'country': 'Philippines',
          'is_default': true,
        },
      ],
    });

    final result = await source.getAddresses();

    expect(result.success, isTrue);
    expect(result.data.map((address) => address.label), ['Address', 'Work']);
    expect(result.data.last.country, 'Philippines');
    expect(result.data.last.isDefault, isTrue);
  });

  test(
    'recognizes a successful create when optional fields are omitted',
    () async {
      final source = _respondWith(201, {
        'success': true,
        'data': {..._storedAddress, 'label': 'Home'},
      });

      final result = await source.createAddress(request);

      expect(result.success, isTrue);
      expect(result.data?.id, 1);
      expect(result.data?.isDefault, isFalse);
    },
  );

  test('returns the API error when listing addresses is refused', () async {
    final source = _respondWith(403, {
      'success': false,
      'message': 'Address access is restricted.',
    });

    final result = await source.getAddresses();

    expect(result.success, isFalse);
    expect(result.error, 'Address access is restricted.');
  });

  test('returns the API validation message when saving is refused', () async {
    final source = _respondWith(422, {
      'success': false,
      'message': 'Enter a shorter address label.',
    });

    final result = await source.createAddress(request);

    expect(result.success, isFalse);
    expect(result.error, 'Enter a shorter address label.');
  });
}
