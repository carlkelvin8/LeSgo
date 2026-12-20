import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:dio/dio.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/di/local_storage_service.dart';

import '../../../../data/data_source/auth_remote_datasource.dart';
import '../../../../data/data_source/dto/auth/register_request_dto.dart';
import '../../../../domain/entities/user.dart';
import 'register_state.dart';

mixin SubmitNotifier on StateNotifier<RegisterState> {
  Future<bool> submitRegistration() async {
    state = state.copyWith(isLoading: true, error: null, registeredUser: null);

    if (state.data.phoneVerificationToken.isEmpty) {
      state = state.copyWith(
        isLoading: false,
        error: 'Verify your phone number by OTP before registering.',
        registeredUser: null,
      );
      return false;
    }

    try {
      if (state.data.firstName.isEmpty ||
          state.data.lastName.isEmpty ||
          state.data.birthday.isEmpty ||
          state.data.email.isEmpty ||
          state.data.password.isEmpty ||
          state.data.phoneNumber.isEmpty ||
          !state.data.hasIdentityVerification ||
          !state.data.termsAccepted) {
        throw Exception('Please complete all required fields');
      }

      final referralCode = state.data.referralCode.trim();

      final registerRequest = RegisterRequestDto(
        name: '${state.data.firstName} ${state.data.lastName}',
        email: state.data.email,
        phone: state.data.phoneNumber,
        phoneVerificationToken: state.data.phoneVerificationToken.isEmpty
            ? null
            : state.data.phoneVerificationToken,
        password: state.data.password,
        passwordConfirmation: state.data.confirmPassword,
        dateOfBirth: _toIsoDate(state.data.birthday),
        referralCode: referralCode.isEmpty ? null : referralCode,
        addressLine1: state.data.address != null
            ? '${state.data.address!.houseNumber} ${state.data.address!.streetName}'
                  .trim()
            : null,
        addressLine2: state.data.address?.deliveryDetails,
        isDefault: state.data.address?.isDefault ?? false,
        city: state.data.address?.city,
        province: state.data.address?.province,
        zipCode: state.data.address?.zipCode,
        latitude: state.data.address?.latitude,
        longitude: state.data.address?.longitude,
        termsAccepted: state.data.termsAccepted,
        privacyAccepted: state.data.termsAccepted,
        idType: state.data.idType,
        idNumber: state.data.idNumber.trim(),
        role: 'customer',
      );

      final authDataSource = getIt<AuthRemoteDataSource>();
      final response = await authDataSource.register(
        registerRequest,
        selfie: XFile(state.data.selfiePath),
        validIdFront: XFile(state.data.validIdFrontPath),
        validIdBack: XFile(state.data.validIdBackPath),
      );

      if (!response.success) {
        throw Exception(
          response.message.isNotEmpty
              ? response.message
              : 'Registration failed. Please try again.',
        );
      }

      final localStorage = getIt<LocalStorageService>();
      if (response.token != null && response.token!.isNotEmpty) {
        await localStorage.saveToken(response.token!);
      }
      if (response.refreshToken != null && response.refreshToken!.isNotEmpty) {
        await localStorage.saveRefreshToken(response.refreshToken!);
      }

      final user = User(
        id: response.user?.id ?? '',
        email: response.user?.email ?? state.data.email,
        name:
            response.user?.name ??
            '${state.data.firstName} ${state.data.lastName}',
        token: response.token ?? '',
      );

      state = state.copyWith(
        registeredUser: user,
        isLoading: false,
        error: null,
      );

      return true;
    } catch (e) {
      bool needsNewPhoneProof = false;
      String errorMessage = 'Registration failed. Please try again.';

      // Extract detailed error message from DioException
      try {
        if (e is DioException) {
          if (e.response != null && e.response!.data != null) {
            final responseData = e.response!.data;

            if (responseData is Map) {
              // Check for Laravel validation errors
              if (responseData.containsKey('errors')) {
                final errors = responseData['errors'];
                final errorMessages = <String>[];
                if (errors is Map) {
                  needsNewPhoneProof = errors.containsKey(
                    'phone_verification_token',
                  );
                  errors.forEach((key, value) {
                    if (value is List) {
                      errorMessages.addAll(value.map((e) => e.toString()));
                    } else {
                      errorMessages.add(value.toString());
                    }
                  });
                }
                if (errorMessages.isNotEmpty) {
                  errorMessage = errorMessages.join('\n');
                }
              } else if (responseData.containsKey('message')) {
                errorMessage = responseData['message'].toString();
              }
            } else if (responseData is String) {
              errorMessage = responseData;
            }
          }
        }
      } catch (_) {}

      state = state.copyWith(
        isLoading: false,
        error: errorMessage,
        data: needsNewPhoneProof
            ? state.data.copyWith(phoneVerificationToken: '')
            : state.data,
        registeredUser: null,
      );
      return false;
    }
  }

  void reset() {
    state = RegisterState();
  }
}

String _toIsoDate(String value) {
  final parts = value.trim().split('/');
  if (parts.length == 3) {
    final month = int.tryParse(parts[0]);
    final day = int.tryParse(parts[1]);
    final year = int.tryParse(parts[2]);
    if (month != null && day != null && year != null) {
      return '${year.toString().padLeft(4, '0')}-'
          '${month.toString().padLeft(2, '0')}-'
          '${day.toString().padLeft(2, '0')}';
    }
  }
  return value;
}
