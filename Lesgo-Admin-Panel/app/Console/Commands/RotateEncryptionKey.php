<?php

namespace App\Console\Commands;

use App\Support\EncryptionRotation;
use App\Support\EncryptionRotationAborted;
use App\Support\EncryptionRotationReport;
use Illuminate\Console\Command;
use Illuminate\Console\ConfirmableTrait;
use Illuminate\Support\Facades\Log;
use Throwable;

class RotateEncryptionKey extends Command
{
    use ConfirmableTrait;

    protected $signature = 'lesgo:rotate-encryption
        {--apply : Rewrite the data (default is a read-only dry run)}
        {--verify : Read-only: succeed only if the CURRENT key alone reads every row}
        {--skip-undecryptable : Leave rows no key can read untouched instead of aborting}
        {--i-have-a-backup : Required with --apply in production: a restorable backup exists}
        {--force : Do not ask for confirmation in production}';

    protected $description = 'Re-encrypt stored ciphertext with the current APP_KEY so APP_PREVIOUS_KEYS can be removed (prints counts only)';

    public function handle(): int
    {
        $apply = (bool) $this->option('apply');
        $verify = (bool) $this->option('verify');
        if ($apply && $verify) {
            $this->error('Use --apply or --verify, not both.');

            return self::FAILURE;
        }

        try {
            $rotation = EncryptionRotation::fromConfig()->allowUndecryptable((bool) $this->option('skip-undecryptable'));
            $fp = $rotation->fingerprints();
            $this->line('Mode: '.($apply ? 'APPLY' : ($verify ? 'VERIFY' : 'DRY RUN (read-only; add --apply to write)')));
            $this->line('Current key fingerprint: '.$fp['current'].'; previous keys: '.count($fp['previous'])
                .($fp['previous'] ? ' ('.implode(', ', $fp['previous']).')' : ''));

            if ($apply) {
                if (! $this->confirmToProceed()) {
                    return self::FAILURE;
                }
                if (app()->isProduction() && ! $this->option('i-have-a-backup')) {
                    $this->error('Refusing to write in production without --i-have-a-backup (take and test a restore first).');

                    return self::FAILURE;
                }
                $report = $rotation->rotate();
            } else {
                $report = $rotation->inspect();
            }
        } catch (EncryptionRotationAborted $e) {
            $this->error($e->getMessage());
            Log::info('encryption rotation refused', ['reason' => $e->getMessage()]);

            return self::FAILURE;
        } catch (Throwable $e) {
            // Only the class: database errors can carry bound values.
            $this->error('Failed with '.get_class($e).'. Any writes were rolled back.');
            Log::info('encryption rotation failed', ['exception' => get_class($e)]);

            return self::FAILURE;
        }

        $this->render($report);
        Log::info('encryption rotation finished', [
            'mode' => $apply ? 'apply' : ($verify ? 'verify' : 'dry-run'),
            'rotated' => $report->totalRotated(),
            'current' => $report->totalCurrent(),
            'rotatable' => $report->totalRotatable(),
            'undecryptable' => $report->strictUndecryptable(),
            'foreign' => $report->foreignUndecryptable(),
        ]);

        if ($verify) {
            $ok = $report->totalRotatable() === 0 && $report->strictUndecryptable() === 0;
            $this->line($ok
                ? 'VERIFY OK: the current key alone reads every row. APP_PREVIOUS_KEYS can be removed.'
                : 'VERIFY FAILED: some rows still need a previous key or cannot be read. Do NOT remove APP_PREVIOUS_KEYS.');

            return $ok ? self::SUCCESS : self::FAILURE;
        }
        if ($apply) {
            $this->line('Done. Next: run with --verify, then remove APP_PREVIOUS_KEYS.');
        }

        return self::SUCCESS;
    }

    private function render(EncryptionRotationReport $report): void
    {
        $rows = [];
        foreach ($report->tables() as $table => $t) {
            $rows[] = $t['missing']
                ? [$table, 'table/column missing', '', '', '', '']
                : [$table, $t['total'], $t['current'], $t['rotatable'], $t['undecryptable'].($t['strict'] ? '' : ' (other app)'), $t['rotated']];
        }
        $this->table(['table', 'rows', 'current key', 'needs rotation', 'unreadable', 'rotated'], $rows);
    }
}
