<?php

namespace App\Services;

use App\Models\Order;
use App\Models\User;
use Illuminate\Http\Request;

/**
 * One booking intent, one order. The app sends the same Idempotency-Key when it repeats a booking
 * whose reply it never got. The unique index on orders (customer_id, idempotency_key) picks the
 * winner; the loser's transaction, wallet charge included, rolls back and it gets the first order.
 *
 * Apps that send no key keep working as before.
 */
final class OrderIdempotency
{
    public const HEADER = 'Idempotency-Key';

    private function __construct(
        private readonly int $customerId,
        private readonly ?string $key,
        private readonly string $hash,
    ) {}

    /** @param  array<string, mixed>  $intent  What the customer asked for. */
    public static function fromRequest(Request $request, User $customer, array $intent): self
    {
        $key = trim((string) $request->header(self::HEADER));

        return new self((int) $customer->id, $key === '' ? null : $key, hash('sha256', (string) json_encode(self::sorted($intent))));
    }

    /** Why this request cannot go on, or null when it can. */
    public function refusal(?Order $existing): ?string
    {
        if ($this->key !== null && preg_match('/^[A-Za-z0-9._:-]{8,100}$/', $this->key) !== 1) {
            return 'The Idempotency-Key header is not valid.';
        }

        return $existing !== null && ! hash_equals((string) $existing->idempotency_hash, $this->hash)
            ? 'This booking changed after it was first sent. Please review it and book again.'
            : null;
    }

    public function existingOrder(): ?Order
    {
        return $this->key === null ? null : Order::query()
            ->where('customer_id', $this->customerId)
            ->where('idempotency_key', $this->key)
            ->first();
    }

    /** @return array<string, string> */
    public function columns(): array
    {
        return $this->key === null ? [] : ['idempotency_key' => $this->key, 'idempotency_hash' => $this->hash];
    }

    private static function sorted(array $value): array
    {
        if (! array_is_list($value)) {
            ksort($value);
        }

        return array_map(static fn ($item) => is_array($item) ? self::sorted($item) : $item, $value);
    }
}
