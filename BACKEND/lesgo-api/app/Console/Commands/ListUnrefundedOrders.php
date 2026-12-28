<?php

namespace App\Console\Commands;

use Illuminate\Console\Command;
use Illuminate\Support\Facades\DB;

/**
 * Lists cancelled orders whose money never went back to the customer or rider.
 *
 * It reads what actually moved (wallet ledger, payments, refunds) instead of the
 * order's payment label, which a direct status change leaves untouched. It only
 * reports: nobody is refunded here. Output has ids and amounts, no personal data.
 */
class ListUnrefundedOrders extends Command
{
    protected $signature = 'orders:unrefunded {--json : Print JSON instead of a table}';

    protected $description = 'List cancelled orders whose payment or rider hold was never returned (read only)';

    private const QUERY = <<<'SQL'
        WITH cancelled AS (
            SELECT o.id, o.customer_id, COALESCE(o.cancelled_at, o.updated_at) AS cancelled_at, o.cancel_reason,
                   (SELECT e.user_id FROM order_tracking_events e
                     WHERE e.order_id = o.id AND e.event_type = 'order_status_changed' AND e.metadata->>'to' = 'cancelled'
                     ORDER BY e.id DESC LIMIT 1) AS admin_id
              FROM orders o WHERE o.status = 'cancelled'
        ), ledger AS (
            SELECT t.source_id AS order_id, t.wallet_id,
                   SUM(CASE WHEN t.type = 'debit' AND t.description LIKE 'LesPay payment for order%' THEN t.amount ELSE 0 END) AS paid,
                   SUM(CASE WHEN t.type = 'debit' AND t.description LIKE 'Shipping fee hold for order%' THEN t.amount ELSE 0 END) AS held,
                   SUM(CASE WHEN t.type = 'credit' AND (t.description LIKE 'Refund for cancelled order%'
                              OR t.description LIKE 'Hold adjustment for order%') THEN t.amount ELSE 0 END) AS returned
              FROM wallet_transactions t WHERE t.source_type = 'App\Models\Order' GROUP BY t.source_id, t.wallet_id
        ), payouts AS (
            SELECT DISTINCT t.source_id AS order_id FROM wallet_transactions t
             WHERE t.source_type = 'App\Models\Order' AND t.type = 'credit'
               AND (t.description LIKE 'Store earnings for order%' OR t.description LIKE 'Delivery fare for order%')
        ), owed AS (
            SELECT l.order_id, CASE WHEN l.paid > 0 THEN 'customer (LesPay wallet)' ELSE 'rider (fee hold)' END AS owed_to,
                   w.user_id, l.paid + l.held - l.returned AS amount, 'never refunded' AS refund_state
              FROM ledger l JOIN wallets w ON w.id = l.wallet_id
             WHERE l.paid + l.held - l.returned >= 0.01
            UNION ALL
            SELECT p.order_id, 'customer (' || LOWER(COALESCE(p.method, 'gateway')) || ')', COALESCE(p.customer_id, c.customer_id), p.amount,
                   COALESCE((SELECT 'refund ' || r.status FROM payment_refunds r WHERE r.payment_id = p.id ORDER BY r.id DESC LIMIT 1), 'never refunded')
              FROM payments p JOIN cancelled c ON c.id = p.order_id
             WHERE p.status = 'paid' AND LOWER(COALESCE(p.method, '')) NOT IN ('wallet', 'cash', 'cod')
               AND NOT EXISTS (SELECT 1 FROM payment_refunds r WHERE r.payment_id = p.id AND r.status = 'completed')
        )
        SELECT c.id AS order_id, SUBSTR(CAST(c.cancelled_at AS varchar), 1, 10) AS cancelled_on, x.owed_to, x.user_id, x.amount, x.refund_state,
               CASE WHEN c.admin_id IS NOT NULL THEN 'admin #' || c.admin_id ELSE 'not recorded' END AS cancelled_by,
               CASE WHEN EXISTS (SELECT 1 FROM payouts s WHERE s.order_id = c.id) THEN 'store or rider was already paid'
                    WHEN EXISTS (SELECT 1 FROM wallet_transactions m JOIN wallets mw ON mw.id = m.wallet_id
                                  WHERE mw.user_id = x.user_id AND m.type = 'credit' AND m.source_type = 'admin_adjustment'
                                    AND m.amount = x.amount AND m.created_at >= c.cancelled_at) THEN 'maybe refunded by hand'
                    WHEN x.refund_state <> 'never refunded' THEN 'check the payment gateway'
                    ELSE '' END AS check_first
          FROM owed x JOIN cancelled c ON c.id = x.order_id
         ORDER BY c.cancelled_at, c.id, x.owed_to
        SQL;

    public function handle(): int
    {
        $rows = DB::transaction(function (): array {
            if (DB::getDriverName() === 'pgsql') {
                DB::statement('SET TRANSACTION READ ONLY');
            }

            return DB::select(self::QUERY);
        });
        $rows = array_map(fn (object $row): array => ['amount' => number_format((float) $row->amount, 2, '.', '')] + (array) $row, $rows);

        if ($this->option('json')) {
            $this->line(json_encode($rows, JSON_THROW_ON_ERROR));

            return self::SUCCESS;
        }

        if ($rows === []) {
            $this->info('No unrefunded cancelled orders found.');

            return self::SUCCESS;
        }

        $columns = ['order_id', 'cancelled_on', 'owed_to', 'user_id', 'amount', 'refund_state', 'cancelled_by', 'check_first'];
        $this->table($columns, array_map(fn (array $row): array => array_map(fn (string $column) => $row[$column], $columns), $rows));
        $this->line(sprintf('%d unreturned amounts, PHP %s in total.', count($rows), number_format(array_sum(array_column($rows, 'amount')), 2)));
        $this->line('Refunds made in the PayMongo dashboard or in cash are not visible here. Check those before paying anyone.');

        return self::SUCCESS;
    }
}
