<?php

namespace App\Services;

use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;
use Illuminate\Validation\ValidationException;

/** Opaque registration credential issued only after server-side OTP verification. */
class RegistrationPhoneProof
{
    public static function normalize(string $phone): string
    {
        // Must be byte-identical to the number Twilio verified (see App\Support\PhoneNumber).
        return \App\Support\PhoneNumber::e164($phone);
    }

    public static function issue(string $phone): string
    {
        $token = Str::random(64);
        DB::table('registration_phone_proofs')->insert([
            'token_hash' => hash('sha256', $token),
            'phone' => self::normalize($phone),
            'expires_at' => now()->addMinutes(10),
            'created_at' => now(),
            'updated_at' => now(),
        ]);
        return $token;
    }

    /** Consume the proof in the same transaction that creates the account. */
    public static function consumeForPhone(?string $phone, ?string $token): string
    {
        if ($phone === null || $token === null) {
            throw ValidationException::withMessages([
                'phone_verification_token' => 'Verify your mobile number by OTP to continue.',
            ]);
        }

        $phone = self::normalize($phone);
        if (!preg_match('/^\+[1-9][0-9]{6,14}$/', $phone)) {
            throw ValidationException::withMessages([
                'phone_number' => 'Enter a valid mobile number.',
            ]);
        }
        self::consume($phone, $token);

        return $phone;
    }

    /** Apply phone changes while the customer row is locked. */
    /** [$otpVerified]: the number was already verified by OTP (older app versions' cache flag). */
    public static function customerProfileAttributes(\App\Models\User $user, array $attributes, ?string $token, bool $otpVerified = false): array
    {
        if (!array_key_exists('phone_number', $attributes) || !$user->isCustomer()) {
            return $attributes;
        }

        $phone = $attributes['phone_number'] ?? '';
        if ($token !== null) {
            $attributes['phone_number'] = self::consumeForPhone($phone !== '' ? $phone : null, $token);
            $attributes['phone_verified_at'] = now();
        } elseif ($otpVerified && $phone !== '') {
            $attributes['phone_number'] = self::normalize($phone);
            $attributes['phone_verified_at'] = now();
        } elseif (self::normalize($phone) !== self::normalize($user->phone_number ?? '')) {
            throw ValidationException::withMessages([
                'phone_verification_token' => 'Verify your new mobile number by OTP before saving it.',
            ]);
        } else {
            unset($attributes['phone_number']);
        }

        return $attributes;
    }

    /** Call inside the account-creation transaction; failure rolls back consumption. */
    public static function consume(string $phone, string $token): void
    {
        $proof = DB::table('registration_phone_proofs')
            ->where('token_hash', hash('sha256', $token))->lockForUpdate()->first();
        if (!$proof || $proof->phone !== self::normalize($phone)
            || $proof->consumed_at !== null || now()->gte($proof->expires_at)) {
            throw ValidationException::withMessages([
                'phone_verification_token' => 'Verify this phone number again before registering.',
            ]);
        }
        DB::table('registration_phone_proofs')->where('id', $proof->id)
            ->update(['consumed_at' => now(), 'updated_at' => now()]);
    }
}
