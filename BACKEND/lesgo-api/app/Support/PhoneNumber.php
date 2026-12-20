<?php

namespace App\Support;

/**
 * The single phone-number normalizer for the whole backend.
 *
 * Everything that sends/verifies an OTP (Twilio), rate-limits by number, counts
 * failed attempts, or stores a verification proof MUST derive its value from this
 * class. Two normalizers that disagree let a caller verify one number while state
 * is recorded against another.
 *
 * A bare 10-digit number starting with 9 ("9171234567", typed after a fixed +63 field) is read as
 * Philippine. That is the SAFE reading: the code is then texted to the Philippine number itself, so
 * whoever typed it can only finish verification if they own that number. Treating it as a foreign
 * "+9…" number while another component treated it as "+639…" let a code delivered abroad mint a
 * proof for a Philippine number (independent security review, H1).
 */
final class PhoneNumber
{
    /**
     * Digits-only international form (no "+"):
     *   09171234567, +63 917 123 4567, 0063917… , 639171234567  ->  639171234567
     */
    public static function canonical(?string $phone): string
    {
        $digits = preg_replace('/\D+/', '', (string) $phone) ?? '';

        // Philippine national format: 0 + 10 digits.
        if (strlen($digits) === 11 && str_starts_with($digits, '09')) {
            return '63'.substr($digits, 1);
        }

        // Philippine mobile without the trunk 0: 9 + 9 digits.
        if (strlen($digits) === 10 && str_starts_with($digits, '9')) {
            return '63'.$digits;
        }

        // International call prefix "00".
        if (str_starts_with($digits, '00')) {
            return substr($digits, 2);
        }

        return $digits;
    }

    /**
     * E.164 form sent to the OTP provider: always "+" + canonical().
     */
    public static function e164(?string $phone): string
    {
        return '+'.self::canonical($phone);
    }
}
