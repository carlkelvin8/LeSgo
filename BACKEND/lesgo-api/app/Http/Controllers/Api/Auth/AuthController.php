<?php

namespace App\Http\Controllers\Api\Auth;

use App\Http\Controllers\Controller;
use App\Http\Requests\LoginRequest;
use App\Http\Requests\RegisterRequest;
use App\Http\Requests\UpdateProfileRequest;
use App\Models\DocumentVerification;
use App\Models\User;
use App\Services\AuthenticationService;
use App\Services\AuditLogger;
use App\Services\AccountDeletionService;
use App\Services\MediaStorageService;
use App\Services\RegistrationDocumentService;
use App\Services\TwoFactorAuthService;
use Illuminate\Auth\AuthenticationException;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Hash;

class AuthController extends Controller
{
    private const PROFILE_PHOTO_LOCKED_MESSAGE =
        'Your profile photo is the selfie taken when you registered and cannot be changed.';

    private function verifySensitiveAction(User $user, array $credentials): bool
    {
        if (!empty($credentials['password'])) {
            return Hash::check($credentials['password'], $user->password);
        }
        if (!empty($credentials['apple_id_token'])) {
            // Destructive actions need a freshly issued Apple token bound to a client nonce.
            return !empty($credentials['apple_nonce'])
                && app(\App\Services\AppleIdentityService::class)
                    ->matches($user, $credentials['apple_id_token'], $credentials['apple_nonce'], 300);
        }
        return !empty($credentials['google_id_token'])
            && app(\App\Services\GoogleIdentityVerifier::class)->matches($user, $credentials['google_id_token']);
    }

    public function __construct(
        private AuthenticationService $authService,
        private AccountDeletionService $accountDeletionService,
        private TwoFactorAuthService $twoFactorService,
    ) {}

    /**
     * @OA\Post(
     *     path="/api/v1/auth/register",
     *     summary="Register a new user",
     *     tags={"Auth"},
     *     @OA\RequestBody(required=true,
     *         @OA\JsonContent(required={"name","email","password","role"},
     *             @OA\Property(property="name", type="string", example="Juan dela Cruz"),
     *             @OA\Property(property="email", type="string", format="email", example="juan@example.com"),
     *             @OA\Property(property="phone_number", type="string", example="+639171234567"),
     *             @OA\Property(property="password", type="string", format="password", example="secret123"),
     *             @OA\Property(property="password_confirmation", type="string", example="secret123"),
     *             @OA\Property(property="role", type="string", enum={"customer","driver","partner_admin"}, example="customer"),
     *             @OA\Property(property="device_name", type="string", example="mobile-app")
     *         )
     *     ),
     *     @OA\Response(response=201, description="Registration successful",
     *         @OA\JsonContent(
     *             @OA\Property(property="success", type="boolean", example=true),
     *             @OA\Property(property="token", type="string"),
     *             @OA\Property(property="user", ref="#/components/schemas/User")
     *         )
     *     ),
     *     @OA\Response(response=422, ref="#/components/schemas/ErrorResponse")
     * )
     */
    public function register(RegisterRequest $request): JsonResponse
    {
        $validated = $request->validated();

        $documentPaths = [];
        $role = $validated['role'] ?? 'customer';
        if ($role === 'customer' || $role === 'partner_admin') {
            try {
                $documentPaths = $role === 'customer'
                    ? RegistrationDocumentService::storeCustomerDocuments($request)
                    : RegistrationDocumentService::storeMerchantDocuments($request);
            } catch (\Throwable $e) {
                \Log::error('Registration document upload failed', [
                    'email' => $validated['email'] ?? null,
                    'error' => $e->getMessage(),
                ]);

                return response()->json([
                    'success' => false,
                    'message' => 'Failed to upload registration documents: ' . $e->getMessage(),
                ], 500);
            }
        }

        try {
        $user = DB::transaction(function () use ($validated, $documentPaths) {
            $phone = \App\Services\RegistrationPhoneProof::consumeForPhone(
                $validated['phone'],
                $validated['phone_verification_token'],
            );
            $user = User::create([
                'name'          => $validated['name'],
                'email'         => $validated['email'],
                'phone_number'  => $phone,
                'phone_verified_at' => now(),
                'date_of_birth' => $validated['date_of_birth'] ?? null,
                'address_line1' => $validated['address_line_1'] ?? null,
                'address_line2' => $validated['address_line_2'] ?? null,
                // The registration selfie is the user's profile photo for every account type.
                'profile_picture' => $documentPaths['selfie_path'] ?? null,
                'profile_photo_url' => $documentPaths['selfie_path'] ?? null,
                'referral_code' => strtoupper(\Illuminate\Support\Str::random(8)),
                'referred_by'   => $validated['role'] === 'customer'
                    ? ($validated['referral_code'] ?? null)
                    : null,
                'points'        => 0,
                'password'      => Hash::make($validated['password']),
                'role'          => $validated['role'],
            ]);

            // Create Partner record for partner_admin registrations
            if ($validated['role'] === 'partner_admin') {
                $partnerName = $validated['restaurant_name'] ?? $validated['name'];
                
                // Generate unique slug from partner name
                $baseSlug = \Illuminate\Support\Str::slug($partnerName);
                $slug = $baseSlug;
                $counter = 1;
                
                // Ensure slug is unique
                while (\App\Models\Partner::where('slug', $slug)->exists()) {
                    $slug = $baseSlug . '-' . $counter;
                    $counter++;
                }
                
                \App\Models\Partner::create([
                    'user_id'          => $user->id,
                    'name'             => $partnerName,
                    'slug'             => $slug,
                    'status'           => 'pending',
                    'category'         => 'restaurant', // Default category
                    'is_open'          => false,
                    'is_featured'      => false,
                    'accepts_online_payment' => false,
                    'support_phone'    => $validated['phone'] ?? null,
                    'support_email'    => $validated['email'] ?? null,
                    'documents'        => array_merge([
                        'zip_code' => $validated['zip_code'] ?? null,
                    ], $documentPaths),
                ]);

                \App\Services\RegistrationFeeService::ensurePaymentRecord($user, \App\Models\RegistrationFeePayment::TYPE_MERCHANT);

                // Create primary branch with location coordinates
                $partner = \App\Models\Partner::where('user_id', $user->id)->first();
                if ($partner) {
                    \App\Models\PartnerBranch::create([
                        'partner_id'   => $partner->id,
                        'name'         => $partnerName . ' (Main)',
                        'address_line1' => $validated['address_line_1'] ?? null,
                        'city'         => $validated['city'] ?? null,
                        'region'       => $validated['province'] ?? null,
                        'country'      => 'Philippines',
                        'postal_code'  => $validated['zip_code'] ?? null,
                        'latitude'     => $validated['latitude'] ?? null,
                        'longitude'    => $validated['longitude'] ?? null,
                        'is_primary'   => true,
                    ]);
                }
            }

            if ($validated['role'] === 'customer') {
                if (!empty($validated['address_line_1'])) {
                    $user->addresses()->create([
                        'label' => 'Home',
                        'contact_name' => $user->name,
                        'contact_phone' => $user->phone_number,
                        'address_line1' => $validated['address_line_1'],
                        'address_line2' => $validated['address_line_2'] ?? null,
                        'city' => $validated['city'] ?? null,
                        'region' => $validated['province'] ?? null,
                        'country' => 'Philippines',
                        'postal_code' => $validated['zip_code'] ?? null,
                        'latitude' => $validated['latitude'] ?? null,
                        'longitude' => $validated['longitude'] ?? null,
                        'is_default' => $validated['is_default'] ?? false,
                    ]);
                }
                DocumentVerification::create([
                    'user_id' => $user->id,
                    'document_type' => 'valid_id',
                    'document_number' => $validated['id_number'],
                    'document_urls' => [
                        MediaStorageService::publicUrl($documentPaths['valid_id_front_path']),
                        MediaStorageService::publicUrl($documentPaths['valid_id_back_path']),
                    ],
                    'description' => 'Submitted during customer registration.',
                    'status' => 'pending',
                    'submitted_at' => now(),
                    'metadata' => [
                        'id_type' => $validated['id_type'],
                        'selfie_url' => MediaStorageService::publicUrl($documentPaths['selfie_path']),
                        'capture_method' => 'camera',
                        'registration_submission' => true,
                    ],
                    'verification_attempts' => 0,
                ]);
            }

            AuditLogger::logAuth('register', $user->id, true);

            return $user;
        });
        } catch (\Throwable $e) {
            RegistrationDocumentService::discardDocuments($documentPaths);

            throw $e;
        }

        $deviceName = $request->input('device_name', 'api-token');
        $tokens = $this->authService->issueTokenPair($user, $deviceName);

        return response()->json([
            'success' => true,
            'message' => 'Registration successful',
            'token'   => $tokens['token'],
            'refresh_token' => $tokens['refresh_token'],
            'expires_in' => $tokens['expires_in'],
            'user'    => $this->formatUserResponse($user),
        ], 201);
    }

    /**
     * @OA\Post(
     *     path="/api/v1/auth/login",
     *     summary="Login and get token",
     *     tags={"Auth"},
     *     @OA\RequestBody(required=true,
     *         @OA\JsonContent(required={"email","password"},
     *             @OA\Property(property="email", type="string", format="email", example="juan@example.com"),
     *             @OA\Property(property="password", type="string", format="password", example="secret123"),
     *             @OA\Property(property="device_name", type="string", example="mobile-app"),
     *             @OA\Property(property="revoke_others", type="boolean", example=false)
     *         )
     *     ),
     *     @OA\Response(response=200, description="Login successful",
     *         @OA\JsonContent(
     *             @OA\Property(property="success", type="boolean", example=true),
     *             @OA\Property(property="token", type="string"),
     *             @OA\Property(property="user", ref="#/components/schemas/User")
     *         )
     *     ),
     *     @OA\Response(response=401, ref="#/components/schemas/ErrorResponse"),
     *     @OA\Response(response=429, description="Too many attempts")
     * )
     */
    public function login(LoginRequest $request): JsonResponse
    {
        $validated = $request->validated();

        $user = $this->authService->authenticate(
            $validated['email'],
            $validated['password'],
            $request->ip(),
            false,
        );

        if ($this->twoFactorService->has2FAEnabled($user)) {
            $twoFactorCode = trim((string) ($validated['two_factor_code'] ?? ''));

            if ($twoFactorCode === '') {
                return response()->json([
                    'success' => false,
                    'message' => 'Enter the code from Google Authenticator to continue.',
                    'two_factor_required' => true,
                    'two_factor_methods' => ['totp', 'backup_code'],
                ], 202);
            }

            $verified = preg_match('/^\d{6}$/', $twoFactorCode) === 1
                ? $this->twoFactorService->verifyTotp($user, $twoFactorCode)
                : $this->twoFactorService->verifyBackupCode($user, $twoFactorCode);

            if (!$verified) {
                return response()->json([
                    'success' => false,
                    'message' => 'The authenticator or backup code is invalid.',
                    'two_factor_required' => true,
                    'two_factor_methods' => ['totp', 'backup_code'],
                ], 422);
            }
        }

        // Audit storage can be temporarily unavailable or out of sync during a
        // deployment. Authentication should still complete; the failure is
        // recorded to the application log for operators to investigate.
        try {
            AuditLogger::logAuth('login', $user->id, true);
        } catch (\Throwable $e) {
            \Log::warning('Authentication audit logging failed after login', [
                'user_id' => $user->id,
                'exception' => $e::class,
            ]);
        }

        if ($request->boolean('revoke_others', false)) {
            $this->authService->revokeAllTokens($user);
        }

        // Load driver profile if user is a driver
        if ($user->isDriver()) {
            $user->load('driverProfile');
        }

        // Load partner if user is a partner admin
        if ($user->isPartnerAdmin() || $user->role === 'partner') {
            $user->load('partner');
        }

        // Load staff record if user is partner staff
        if ($user->isPartnerStaff()) {
            $user->load('partnerStaff.partner');
        }

        $deviceName = $request->input('device_name', 'api-token');
        $tokens = $this->authService->issueTokenPair($user, $deviceName);

        return response()->json([
            'success' => true,
            'message' => 'Login successful',
            'token'   => $tokens['token'],
            'refresh_token' => $tokens['refresh_token'],
            'expires_in' => $tokens['expires_in'],
            'user'    => $this->formatUserResponse($user),
        ]);
    }

    /**
     * @OA\Get(
     *     path="/api/v1/auth/me",
     *     summary="Get authenticated user",
     *     tags={"Auth"},
     *     security={{"sanctum":{}}},
     *     @OA\Response(response=200, description="Current user",
     *         @OA\JsonContent(@OA\Property(property="user", ref="#/components/schemas/User"))
     *     ),
     *     @OA\Response(response=401, ref="#/components/schemas/ErrorResponse")
     * )
     */
    public function me(Request $request): JsonResponse
    {
        $user = $request->user();
        
        // Load driver profile if user is a driver
        if ($user->isDriver()) {
            $user->load('driverProfile');
        }

        // Load partner if user is a partner admin
        if ($user->isPartnerAdmin() || $user->role === 'partner') {
            $user->load('partner');
        }

        // Load staff record if user is partner staff
        if ($user->isPartnerStaff()) {
            $user->load('partnerStaff.partner');
        }

        return response()->json([
            'success' => true,
            'user'    => $this->formatUserResponse($user),
        ]);
    }

    /**
     * @OA\Put(
     *     path="/api/v1/auth/me",
     *     summary="Update authenticated user profile",
     *     tags={"Auth"},
     *     security={{"sanctum":{}}},
     *     @OA\RequestBody(required=true,
     *         @OA\JsonContent(
     *             @OA\Property(property="name", type="string"),
     *             @OA\Property(property="phone_number", type="string"),
     *             @OA\Property(property="current_password", type="string"),
     *             @OA\Property(property="password", type="string"),
     *             @OA\Property(property="password_confirmation", type="string")
     *         )
     *     ),
     *     @OA\Response(response=200, description="Profile updated",
     *         @OA\JsonContent(@OA\Property(property="user", ref="#/components/schemas/User"))
     *     ),
     *     @OA\Response(response=422, ref="#/components/schemas/ErrorResponse")
     * )
     */
    public function updateProfile(UpdateProfileRequest $request): JsonResponse
    {
        $validated = $request->validated();
        $user = $request->user();
        $phoneProof = $validated['phone_verification_token'] ?? null;
        unset($validated['phone_verification_token']);

        // The profile photo is the live selfie taken during registration and
        // cannot be replaced. Refuse a new image; ignore an echoed current URL
        // (older app versions send it back with every profile save).
        $sentPhoto = (string) ($validated['profile_photo_url'] ?? $validated['profile_picture'] ?? '');
        if (str_starts_with($sentPhoto, 'data:image')) {
            return response()->json([
                'success' => false,
                'message' => self::PROFILE_PHOTO_LOCKED_MESSAGE,
                'error_code' => 'PROFILE_PHOTO_LOCKED',
            ], 403);
        }
        unset($validated['profile_photo_url'], $validated['profile_picture']);

        // Handle base64 profile photo
        if (isset($validated['profile_photo_url']) && str_starts_with($validated['profile_photo_url'], 'data:image')) {
            try {
                // Delete the old picture only if it is this user's own upload.
                $oldPhoto = $user->getRawOriginal('profile_photo_url');
                if (MediaStorageService::isOwnedProfilePath((int) $user->id, $oldPhoto)) {
                    MediaStorageService::deleteIfExists($oldPhoto);
                }

                // Extract base64 data
                $image = $validated['profile_photo_url'];
                $image = str_replace('data:image/png;base64,', '', $image);
                $image = str_replace('data:image/jpg;base64,', '', $image);
                $image = str_replace('data:image/jpeg;base64,', '', $image);
                $image = str_replace(' ', '+', $image);
                $imageData = base64_decode($image);

                // Generate unique filename
                $filename = 'profile_pictures/' . $user->id . '_' . time() . '.jpg';
                
                MediaStorageService::putContents($filename, $imageData);
                
                // Update the validated data with the file path
                $validated['profile_photo_url'] = $filename;
            } catch (\Exception $e) {
                \Log::error('Failed to process profile photo: ' . $e->getMessage());
                // Remove profile_photo_url from validated data if processing failed
                unset($validated['profile_photo_url']);
            }
        } elseif (isset($validated['profile_photo_url'])) {
            $validated['profile_photo_url'] = MediaStorageService::normalizeStoredPath(
                $validated['profile_photo_url']
            );
        }

        // Email and phone are sign-in and recovery identifiers. A stolen
        // session must not be able to swap them and then take the account
        // over through password reset or OTP login.
        $consumedPhoneVerificationKey = null;
        if (array_key_exists('email', $validated)
            && strtolower((string) $validated['email']) !== strtolower((string) $user->email)) {
            if (empty($validated['current_password'])
                || ! Hash::check($validated['current_password'], (string) $user->password)) {
                return response()->json([
                    'success' => false,
                    'message' => 'Enter your current password to change your email.',
                    'error_code' => 'EMAIL_CHANGE_REQUIRES_PASSWORD',
                ], 422);
            }
        }

        // Customers change their number through the in-app OTP step; the
        // rider/merchant apps do not send one yet, so they are not gated here.
        $newPhoneDigits = preg_replace('/\D/', '', (string) ($validated['phone_number'] ?? ''));
        $oldPhoneDigits = preg_replace('/\D/', '', (string) $user->phone_number);
        // New app versions send the one-time phone_verification_token; older
        // ones rely on the verify-OTP call having marked the number in cache.
        if ($user->isCustomer() && $phoneProof === null && $newPhoneDigits !== ''
            && substr($newPhoneDigits, -10) !== substr($oldPhoneDigits, -10)) {
            $phoneKey = RegistrationDocumentService::phoneVerificationCacheKey($validated['phone_number']);
            if (! \Illuminate\Support\Facades\Cache::has($phoneKey)) {
                $message = 'Verify your new phone number with the code we send you before saving it.';
                return response()->json([
                    'success' => false,
                    'message' => $message,
                    'error_code' => 'PHONE_CHANGE_REQUIRES_OTP',
                    'errors' => ['phone_verification_token' => [$message]],
                ], 422);
            }
            $consumedPhoneVerificationKey = $phoneKey;
        }

        // Verify current password if changing password
        if (isset($validated['password'])) {
            if (!Hash::check($validated['current_password'], $user->password)) {
                return response()->json([
                    'success' => false,
                    'message' => 'Current password is incorrect',
                ], 422);
            }

            $validated['password'] = Hash::make($validated['password']);
            
            // Revoke all tokens on password change
            $this->authService->revokeAllTokens($user);
        }

        unset($validated['current_password'], $validated['password_confirmation']);
        // Credential material must never be copied into audit payloads.
        $auditFields = array_values(array_diff(array_keys($validated), ['password']));
        $oldData = $user->only($auditFields);

        // A client may only point its profile at an image it uploaded itself.
        // Anything else (another user's object, an arbitrary URL) is refused,
        // and it is never deleted on the next change.
        $userId = (int) $user->id;
        $pictureOwned = isset($validated['profile_picture'])
            && MediaStorageService::isOwnedProfilePath($userId, $validated['profile_picture']);
        $photoOwned = isset($validated['profile_photo_url'])
            && MediaStorageService::isOwnedProfilePath($userId, $validated['profile_photo_url']);

        if ((isset($validated['profile_picture']) && ! $pictureOwned)
            || (isset($validated['profile_photo_url']) && ! $photoOwned && ! $pictureOwned)) {
            return response()->json([
                'success' => false,
                'message' => 'Upload a profile picture first, then use the returned path.',
            ], 422);
        }

        $previousPicture = null;
        if ($pictureOwned) {
            $previousPicture = $user->getRawOriginal('profile_picture');
            $validated['profile_picture'] = MediaStorageService::normalizeStoredPath(
                $validated['profile_picture']
            );
            if (isset($validated['profile_photo_url'])) {
                // Keep both columns on the same verified object.
                $validated['profile_photo_url'] = $validated['profile_picture'];
            }
        } elseif ($photoOwned) {
            $previousPicture = $user->getRawOriginal('profile_picture');
            $validated['profile_picture'] = $validated['profile_photo_url'];
        }

        if ($previousPicture !== null
            && (! MediaStorageService::isOwnedProfilePath($userId, $previousPicture)
                || MediaStorageService::normalizeStoredPath($previousPicture) === $validated['profile_picture'])) {
            $previousPicture = null;
        }

        if ($user->isCustomer() && array_key_exists('phone_number', $validated)) {
            $otpVerified = $consumedPhoneVerificationKey !== null;
            $user = DB::transaction(function () use ($user, $validated, $phoneProof, $otpVerified) {
                $current = User::query()->lockForUpdate()->findOrFail($user->id);
                $current->update(\App\Services\RegistrationPhoneProof::customerProfileAttributes(
                    $current, $validated, $phoneProof, $otpVerified,
                ));

                return $current;
            });
        } else {
            $user->update($validated);
        }

        if ($consumedPhoneVerificationKey !== null) {
            // One verification authorizes one change.
            \Illuminate\Support\Facades\Cache::forget($consumedPhoneVerificationKey);
        }

        if ($previousPicture !== null) {
            try {
                MediaStorageService::deleteIfExists($previousPicture);
            } catch (\Throwable $cleanupError) {
                \Log::warning('Old profile picture cleanup skipped', [
                    'user_id' => $user->id,
                    'error'   => $cleanupError->getMessage(),
                ]);
            }
        }

        AuditLogger::logModification(
            'update',
            'User',
            $user->id,
            $oldData,
            $user->only($auditFields),
            $user->id
        );

        // Create new token if password was changed
        $newToken = null;
        if (isset($validated['password'])) {
            $newToken = $this->authService->createToken($user, 'api-token');
        }

        return response()->json([
            'success' => true,
            'message' => 'Profile updated successfully',
            'user'    => $this->formatUserResponse($user->fresh()),
            'token'   => $newToken,
        ]);
    }

    /**
     * @OA\Post(
     *     path="/api/v1/auth/logout",
     *     summary="Logout current session",
     *     tags={"Auth"},
     *     security={{"sanctum":{}}},
     *     @OA\Response(response=200, description="Logged out successfully")
     * )
     */
    public function logout(Request $request): JsonResponse
    {
        $this->authService->revokeCurrentToken($request->user());

        return response()->json([
            'success' => true,
            'message' => 'Logged out successfully',
        ]);
    }

    /**
     * @OA\Post(
     *     path="/api/v1/auth/refresh",
     *     summary="Refresh authentication token",
     *     tags={"Auth"},
     *     security={{"sanctum":{}}},
     *     @OA\RequestBody(
     *         @OA\JsonContent(
     *             @OA\Property(property="device_name", type="string", example="mobile-app")
     *         )
     *     ),
     *     @OA\Response(response=200, description="Token refreshed successfully",
     *         @OA\JsonContent(
     *             @OA\Property(property="success", type="boolean", example=true),
     *             @OA\Property(property="token", type="string"),
     *             @OA\Property(property="expires_in", type="integer", example=3600),
     *             @OA\Property(property="user", ref="#/components/schemas/User")
     *         )
     *     ),
     *     @OA\Response(response=401, ref="#/components/schemas/ErrorResponse")
     * )
     */
    public function refresh(Request $request): JsonResponse
    {
        // /refresh remains public for refresh-token clients, while older
        // clients may exchange an access token. Resolve an optional Sanctum
        // identity without requiring auth middleware for refresh-token users.
        if ($request->bearerToken() && ! $request->user()) {
            $sanctumUser = Auth::guard('sanctum')->user();
            if ($sanctumUser) {
                Auth::shouldUse('sanctum');
                $request->setUserResolver(fn () => $sanctumUser);
            }
        }

        if ($request->filled('refresh_token')) {
            try {
                $deviceName = $request->input('device_name', 'api-token');
                $result = $this->authService->rotateRefreshToken(
                    $request->input('refresh_token'),
                    $deviceName
                );

                // Refresh rotation invalidates the access token used for this
                // request as well, so old access tokens cannot remain valid.
                if ($request->user()) {
                    $this->authService->revokeCurrentAccessToken($request->user());
                }

                $user = $result['user'];
                $this->loadUserRelations($user);

                return response()->json([
                    'success' => true,
                    'message' => 'Token refreshed successfully',
                    'token' => $result['accessToken'],
                    'refresh_token' => $result['refreshToken'],
                    'expires_in' => 3600,
                    'user' => $this->formatUserResponse($user),
                ]);
            } catch (AuthenticationException $e) {
                return response()->json([
                    'success' => false,
                    'message' => $e->getMessage(),
                ], 401);
            }
        }

        $user = $request->user();
        if (!$user) {
            return response()->json([
                'success' => false,
                'message' => 'Refresh token is required.',
            ], 401);
        }

        if ($user->is_active === false) {
            return response()->json([
                'success' => false,
                'message' => 'Account is deactivated.',
            ], 403);
        }

        // The access-token fallback must not become a way around 2FA. A
        // refresh-token rotation is already bound to a token pair issued after
        // login, but minting a fresh pair from a bearer token requires a new
        // 2FA proof whenever the account has 2FA enabled.
        if ($this->twoFactorService->has2FAEnabled($user)) {
            $request->validate([
                'two_factor_code' => ['required', 'string', 'max:20'],
            ]);

            $code = trim((string) $request->input('two_factor_code'));
            $verified = preg_match('/^\\d{6}$/', $code) === 1
                ? $this->twoFactorService->verifyTotp($user, $code)
                : $this->twoFactorService->verifyBackupCode($user, $code);

            if (! $verified) {
                return response()->json([
                    'success' => false,
                    'message' => 'The authenticator or backup code is invalid.',
                    'two_factor_required' => true,
                ], 422);
            }
        }

        $this->loadUserRelations($user);

        $this->authService->revokeCurrentToken($user);

        $deviceName = $request->input('device_name', 'api-token');
        $tokens = $this->authService->issueTokenPair($user, $deviceName);

        return response()->json([
            'success' => true,
            'message' => 'Token refreshed successfully',
            'token' => $tokens['token'],
            'refresh_token' => $tokens['refresh_token'],
            'expires_in' => $tokens['expires_in'],
            'user' => $this->formatUserResponse($user),
        ]);
    }

    /**
     * @OA\Post(
     *     path="/api/v1/auth/change-password",
     *     summary="Change password for signed-in user",
     *     tags={"Auth"},
     *     security={{"sanctum":{}}},
     *     @OA\Response(response=200, description="Password updated")
     * )
     */
    public function changePassword(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'current_password' => 'required|string',
            'password' => 'required|string|min:8|confirmed',
            'device_name' => 'nullable|string|max:100',
        ]);

        $user = $request->user();

        if (!Hash::check($validated['current_password'], $user->password)) {
            return response()->json([
                'success' => false,
                'message' => 'Current password is incorrect',
            ], 422);
        }

        $user->update([
            'password' => Hash::make($validated['password']),
        ]);

        $this->authService->revokeAllTokens($user);

        AuditLogger::logAuth('password_changed', $user->id, true);

        $deviceName = $validated['device_name'] ?? 'api-token';
        $tokens = $this->authService->issueTokenPair($user->fresh(), $deviceName);

        return response()->json([
            'success' => true,
            'message' => 'Password updated successfully',
            'token' => $tokens['token'],
            'refresh_token' => $tokens['refresh_token'],
            'expires_in' => $tokens['expires_in'],
            'user' => $this->formatUserResponse($user->fresh()),
        ]);
    }

    /**
     * @OA\Post(
     *     path="/api/v1/auth/account/deactivate",
     *     summary="Deactivate signed-in account",
     *     tags={"Auth"},
     *     security={{"sanctum":{}}},
     *     @OA\Response(response=200, description="Account deactivated")
     * )
     */
    public function deactivateAccount(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'password' => 'nullable|required_without_all:google_id_token,apple_id_token|string',
            'google_id_token' => 'nullable|required_without_all:password,apple_id_token|string',
            'apple_id_token' => 'nullable|required_without_all:password,google_id_token|string',
            'apple_nonce' => 'nullable|required_with:apple_id_token|string|max:255',
            'reason' => 'nullable|string|max:500',
        ]);

        $user = $request->user();

        if ($this->accountDeletionService->isPermanentlyDeleted($user)) {
            return response()->json([
                'success' => false,
                'message' => 'This account has already been deleted.',
            ], 422);
        }

        if (!$this->verifySensitiveAction($user, $validated)) {
            return response()->json([
                'success' => false,
                'message' => 'Account verification failed.',
            ], 422);
        }

        $user->update([
            'is_active' => false,
            'deactivated_at' => now(),
            'deactivation_reason' => $validated['reason'] ?? null,
        ]);

        $this->authService->revokeAllTokens($user);

        AuditLogger::logAuth('account_deactivated', $user->id, true);

        return response()->json([
            'success' => true,
            'message' => 'Your account has been deactivated.',
        ]);
    }

    /**
     * @OA\Post(
     *     path="/api/v1/auth/account/delete",
     *     summary="Permanently delete signed-in customer account",
     *     tags={"Auth"},
     *     security={{"sanctum":{}}},
     *     @OA\Response(response=200, description="Account permanently deleted")
     * )
     */
    public function deleteAccount(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'password' => 'nullable|required_without_all:google_id_token,apple_id_token|string',
            'google_id_token' => 'nullable|required_without_all:password,apple_id_token|string',
            'apple_id_token' => 'nullable|required_without_all:password,google_id_token|string',
            'apple_nonce' => 'nullable|required_with:apple_id_token|string|max:255',
            'apple_authorization_code' => 'nullable|string|max:2048',
            'confirmation' => 'required|string|in:DELETE',
            'reason' => 'nullable|string|max:500',
        ]);

        $user = $request->user();

        if (!$this->verifySensitiveAction($user, $validated)) {
            return response()->json([
                'success' => false,
                'message' => 'Account verification failed.',
            ], 422);
        }

        // Best-effort: Apple requires revoking Sign in with Apple tokens on deletion.
        if (!empty($validated['apple_authorization_code']) && !empty($user->apple_id)) {
            app(\App\Services\AppleIdentityService::class)
                ->revokeAuthorizationCode($validated['apple_authorization_code']);
        }

        try {
            if ($user->isCustomer()) {
                $this->accountDeletionService->permanentlyDeleteCustomer(
                    $user,
                    $validated['reason'] ?? null
                );
            } elseif ($user->isDriver()) {
                $this->accountDeletionService->permanentlyDeleteDriver(
                    $user,
                    $validated['reason'] ?? null
                );
            } elseif ($user->isPartnerAdmin()) {
                $this->accountDeletionService->permanentlyDeleteMerchantOwner(
                    $user,
                    $validated['reason'] ?? null
                );
            } elseif ($user->isPartnerStaff()) {
                $this->accountDeletionService->permanentlyDeleteMerchantStaff(
                    $user,
                    $validated['reason'] ?? null
                );
            } else {
                return response()->json([
                    'success' => false,
                    'message' => 'Permanent account deletion is not available for this account type. Please contact support.',
                ], 403);
            }
        } catch (\Illuminate\Validation\ValidationException $e) {
            return response()->json([
                'success' => false,
                'message' => collect($e->errors())->flatten()->first()
                    ?? 'Unable to delete account.',
                'errors' => $e->errors(),
            ], 422);
        }

        return response()->json([
            'success' => true,
            'message' => 'Your account has been permanently deleted.',
        ]);
    }

    /**
     * @OA\Post(
     *     path="/api/v1/auth/me/profile-picture",
     *     summary="Upload profile picture",
     *     tags={"Auth"},
     *     security={{"sanctum":{}}},
     *     @OA\RequestBody(required=true,
     *         @OA\MediaType(
     *             mediaType="multipart/form-data",
     *             @OA\Schema(
     *                 @OA\Property(property="profile_picture", type="string", format="binary")
     *             )
     *         )
     *     ),
     *     @OA\Response(response=200, description="Profile picture uploaded successfully")
     * )
     */
    public function uploadProfilePicture(Request $request): JsonResponse
    {
        // The profile photo is the live selfie taken during registration.
        return response()->json([
            'success' => false,
            'message' => self::PROFILE_PHOTO_LOCKED_MESSAGE,
            'error_code' => 'PROFILE_PHOTO_LOCKED',
        ], 403);
    }

    /**
     * @OA\Post(
     *     path="/api/v1/auth/logout-all",
     *     summary="Logout from all devices",
     *     tags={"Auth"},
     *     security={{"sanctum":{}}},
     *     @OA\Response(response=200, description="Logged out from all devices")
     * )
     */
    public function logoutAll(Request $request): JsonResponse
    {
        $this->authService->revokeAllTokens($request->user());

        return response()->json([
            'success' => true,
            'message' => 'Logged out from all devices',
        ]);
    }

    /**
     * @OA\Post(
     *     path="/api/v1/auth/fcm-token",
     *     summary="Register or update FCM push token",
     *     tags={"Auth"},
     *     security={{"sanctum":{}}},
     *     @OA\RequestBody(required=true,
     *         @OA\JsonContent(required={"fcm_token"},
     *             @OA\Property(property="fcm_token", type="string", example="dGhpcyBpcyBhIHRlc3Q...")
     *         )
     *     ),
     *     @OA\Response(response=200, description="FCM token registered")
     * )
     */
    public function registerFcmToken(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'fcm_token' => 'required|string|max:512',
        ]);

        $request->user()->update(['fcm_token' => $validated['fcm_token']]);

        return response()->json(['success' => true, 'message' => 'FCM token registered']);
    }

    /**
     * Format user data for API response.
     */
    private function formatUserResponse(?User $user): ?array
    {
        if (!$user) {
            return null;
        }

        $user->refresh();

        $userData = $user->only([
            'id',
            'name',
            'email',
            'phone_number',
            'phone_verified_at',
            'date_of_birth',
            'address_line1',
            'address_line2',
            'profile_photo_url',
            'profile_picture',
            'referral_code',
            'referred_by',
            'points',
            'role',
            'email_verified_at',
            'created_at',
            'updated_at',
        ]);

        if (empty($userData['profile_photo_url']) && !empty($userData['profile_picture'])) {
            $userData['profile_photo_url'] = $userData['profile_picture'];
        }

        foreach (['profile_photo_url', 'profile_picture'] as $field) {
            $userData[$field] = MediaStorageService::publicUrl($userData[$field] ?? null);
        }

        if (empty($userData['referral_code'])) {
            $generated = strtoupper(substr(md5((string) $user->id), 0, 8));
            $user->update(['referral_code' => $generated]);
            $userData['referral_code'] = $generated;
        }

        // Include driver_profile if exists
        if ($user->driverProfile) {
            $profile = $user->driverProfile;
            // `vehicle_plate` is a legacy attribute that is not a column anymore; reading
            // it as a property throws in strict model mode (non-production), which made
            // login fail with a 500 for every rider who had no plate number yet.
            $plateNumber = $profile->plate_number ?? ($profile->getAttributes()['vehicle_plate'] ?? null);

            $userData['driver_profile'] = [
                'id' => $profile->id,
                'vehicle_type' => $profile->vehicle_type,
                'plate_number' => $plateNumber,
                'license_number' => $profile->license_number,
                'status' => $profile->status,
                'package_tier' => $profile->package_tier ?? 'basic',
                'commission_rate' => \App\Services\RiderCommissionService::resolveCommissionRate($profile),
                'last_latitude' => $profile->last_latitude,
                'last_longitude' => $profile->last_longitude,
            ];
        }

        // Include registration fee status for rider/merchant (critical for frontend status display)
        if (\App\Services\RegistrationFeeService::accountTypeForUser($user) !== null) {
            try {
                $userData['registration_fee'] = \App\Services\RegistrationFeeService::getStatusForUser($user);
            } catch (\Throwable $e) {
                $userData['registration_fee'] = null;
            }
        }

        // Include partner_id if user has a partner
        if ($user->partner) {
            $userData['partner_id'] = $user->partner->id;
        }

        // Include staff data if user is partner staff
        if ($user->partnerStaff) {
            $userData['partner_id'] = $user->partnerStaff->partner_id;
            $userData['staff'] = [
                'id'            => $user->partnerStaff->id,
                'role'          => $user->partnerStaff->role,
                'permissions'   => $user->partnerStaff->permissions,
                'is_active'     => $user->partnerStaff->is_active,
                'partner_name'  => $user->partnerStaff->partner?->name,
            ];
        }

        return $userData;
    }

    private function loadUserRelations(User $user): void
    {
        if ($user->isDriver()) {
            $user->load('driverProfile');
        }

        if ($user->isPartnerAdmin() || $user->role === 'partner') {
            $user->load('partner');
        }

        if ($user->isPartnerStaff()) {
            $user->load('partnerStaff.partner');
        }
    }
}
