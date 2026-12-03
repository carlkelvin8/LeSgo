<?php

namespace Tests\Unit;

use App\Services\RegistrationPhoneProof;
use App\Services\SmsService;
use App\Services\TwilioVerifyService;
use App\Support\PhoneNumber;
use PHPUnit\Framework\Attributes\DataProvider;
use PHPUnit\Framework\TestCase;
use ReflectionClass;
use ReflectionMethod;

class PhoneNumberTest extends TestCase
{
    #[DataProvider('equivalentPhilippineFormats')]
    public function test_equivalent_formats_share_one_canonical_form(string $input): void
    {
        $this->assertSame('639171234567', PhoneNumber::canonical($input));
    }

    public static function equivalentPhilippineFormats(): array
    {
        return [
            'local 09' => ['09171234567'],
            'local spaced' => ['0917 123 4567'],
            'e164' => ['+639171234567'],
            'e164 formatted' => ['+63 (917) 123-4567'],
            'bare 63' => ['639171234567'],
            'no trunk zero (typed after a +63 field)' => ['9171234567'],
            '0063 prefix' => ['00639171234567'],
        ];
    }

    public function test_different_numbers_stay_different_and_empty_is_empty(): void
    {
        $this->assertNotSame(PhoneNumber::canonical('09171234567'), PhoneNumber::canonical('09171234568'));
        $this->assertSame('', PhoneNumber::canonical(null));
        $this->assertSame('14155550100', PhoneNumber::canonical('+1 (415) 555-0100'));
    }

    /**
     * Regression for the independent review's H1: every component that touches an OTP must resolve a
     * given input to the SAME number, or a code delivered to one number can mint a proof for another.
     */
    #[DataProvider('mixedInputs')]
    public function test_otp_target_proof_sms_and_rate_limit_keys_always_agree(string $input): void
    {
        $twilio = new ReflectionMethod(TwilioVerifyService::class, 'normalizePhoneNumber');
        $twilio->setAccessible(true);
        $twilioTarget = $twilio->invoke((new ReflectionClass(TwilioVerifyService::class))->newInstanceWithoutConstructor(), $input);

        $sms = new ReflectionMethod(SmsService::class, 'normalizePhone');
        $sms->setAccessible(true);
        $smsTarget = $sms->invoke((new ReflectionClass(SmsService::class))->newInstanceWithoutConstructor(), $input);

        $expected = '+'.PhoneNumber::canonical($input);

        $this->assertSame($expected, $twilioTarget, 'OTP target');
        $this->assertSame($expected, RegistrationPhoneProof::normalize($input), 'registration proof');
        $this->assertSame($expected, $smsTarget, 'SMS target');
    }

    public static function mixedInputs(): array
    {
        return [
            'review exploit input (10 digits starting 9)' => ['9611234567'],
            'local 09' => ['09171234567'],
            'formatted e164' => ['+63 917 123 4567'],
            'foreign e164' => ['+1 415 555 0100'],
            '00 prefix' => ['0063 917 123 4567'],
            'bare 63' => ['639171234567'],
        ];
    }
}
