<?php

namespace App\Services;

use App\Models\DocumentVerification;
use App\Models\User;

/**
 * Decides whether a customer's identity has been verified, and what that
 * unlocks. Cash on Delivery stays locked until an admin approves their ID.
 */
class IdentityVerificationService
{
    public const VERIFIED = 'verified';

    public const PENDING = 'pending';

    public const REJECTED = 'rejected';

    public const EXPIRED = 'expired';

    public const NOT_SUBMITTED = 'not_submitted';

    /** Document types that prove who the customer is. */
    private const ID_DOCUMENT_TYPES = ['valid_id', 'drivers_license'];

    public static function statusFor(User $user): string
    {
        $documents = DocumentVerification::query()
            ->where('user_id', $user->id)
            ->whereIn('document_type', self::ID_DOCUMENT_TYPES)
            ->orderByDesc('id')
            ->get(['id', 'status', 'expires_at']);

        if ($documents->isEmpty()) {
            return self::NOT_SUBMITTED;
        }

        // One approved, unexpired ID is enough, whatever happened to later uploads.
        if ($documents->contains(fn (DocumentVerification $d) => $d->isApproved() && ! $d->isExpired())) {
            return self::VERIFIED;
        }

        if ($documents->contains(fn (DocumentVerification $d) => $d->canBeReviewed())) {
            return self::PENDING;
        }

        return $documents->first()->isRejected() ? self::REJECTED : self::EXPIRED;
    }

    /** Only customers are gated; merchants and admins booking are not. */
    public static function canUseCashOnDelivery(User $user, ?string $status = null): bool
    {
        if (! config('checkout.cod_requires_verified_id') || ! $user->isCustomer()) {
            return true;
        }

        return ($status ?? self::statusFor($user)) === self::VERIFIED;
    }

    /** Why cash is refused, or null when it is allowed. Kept under 160 characters for the apps. */
    public static function cashOnDeliveryRefusal(User $user): ?string
    {
        if (! config('checkout.cod_requires_verified_id') || ! $user->isCustomer()) {
            return null;
        }

        return match (self::statusFor($user)) {
            self::VERIFIED => null,
            self::PENDING => 'Cash on Delivery unlocks once your ID is verified. While waiting for verification, please pay with LesPay.',
            self::REJECTED => 'Your ID was not approved. Resubmit it to unlock Cash on Delivery, or pay with LesPay for now.',
            self::EXPIRED => 'Your ID has expired. Submit a new one to unlock Cash on Delivery, or pay with LesPay for now.',
            default => 'Verify your ID to unlock Cash on Delivery. In the meantime, please pay with LesPay.',
        };
    }
}
