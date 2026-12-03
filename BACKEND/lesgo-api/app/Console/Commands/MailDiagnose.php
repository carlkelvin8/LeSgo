<?php

namespace App\Console\Commands;

use Illuminate\Console\Command;
use Illuminate\Support\Facades\Mail;
use Throwable;

class MailDiagnose extends Command
{
    /**
     * The name and signature of the console command.
     *
     * @var string
     */
    protected $signature = 'mail:diagnose {to : Address that should receive the test email}';

    /**
     * The console command description.
     *
     * @var string
     */
    protected $description = 'Show the active mail configuration (without secrets) and send a test email';

    /**
     * Execute the console command.
     */
    public function handle(): int
    {
        $mailer = (string) config('mail.default');
        $config = (array) config("mail.mailers.{$mailer}", []);

        // Never print credential values, only whether they are present and a
        // short one-way fingerprint to compare against a known-good value.
        $password = (string) ($config['password'] ?? '');
        $this->table(['Setting', 'Value'], [
            ['mailer', $mailer],
            ['transport', $config['transport'] ?? '(unknown mailer)'],
            ['host', $config['host'] ?? '-'],
            ['port', $config['port'] ?? '-'],
            ['scheme', $config['scheme'] ?? '(auto)'],
            ['username', empty($config['username']) ? 'NOT SET' : 'set'],
            ['password', $password === '' ? 'NOT SET' : 'set'],
            ['password length', strlen($password)],
            ['password has spaces/quotes', preg_match('/[\s"\']/', $password) ? 'YES (remove them)' : 'no'],
            ['password fingerprint', $password === '' ? '-' : substr(hash('sha256', $password), 0, 8)],
            ['from address', config('mail.from.address') ?: 'NOT SET'],
            ['from name', config('mail.from.name') ?: 'NOT SET'],
        ]);

        if (in_array($mailer, ['log', 'array'], true)) {
            $this->warn("Mailer '{$mailer}' never delivers email. Set MAIL_MAILER to a real transport.");

            return Command::FAILURE;
        }

        $to = (string) $this->argument('to');
        $this->info("Sending a test email to {$to}...");

        try {
            Mail::raw(
                'This is a LeSgo mail configuration test. No action is needed.',
                fn ($message) => $message->to($to)->subject('LeSgo mail test'),
            );
        } catch (Throwable $e) {
            $this->error('Send failed: '.get_class($e));
            $this->line($e->getMessage());
            $this->newLine();
            $this->line($this->hint($e->getMessage()));

            return Command::FAILURE;
        }

        $this->info('Sent. Check the inbox (and spam folder) of '.$to.'.');

        return Command::SUCCESS;
    }

    private function hint(string $error): string
    {
        $lower = strtolower($error);

        return match (true) {
            str_contains($lower, '535') || str_contains($lower, 'username and password not accepted')
                => 'Hint: the SMTP server rejected the login. For Gmail, MAIL_PASSWORD must be a 16-character App Password (requires 2-Step Verification), not the account password.',
            str_contains($lower, '127.0.0.1') || str_contains($lower, 'localhost')
                => 'Hint: MAIL_HOST is not configured in this environment, so the default 127.0.0.1 is used.',
            str_contains($lower, 'timed out') || str_contains($lower, 'connection could not be established')
                => 'Hint: the SMTP host/port is unreachable from this server. Check MAIL_HOST/MAIL_PORT, or try port 587 with MAIL_SCHEME=smtp.',
            str_contains($lower, 'from') && str_contains($lower, 'header')
                => 'Hint: MAIL_FROM_ADDRESS is missing.',
            str_contains($lower, 'sending limit')
                => 'Hint: the provider\'s daily sending limit was reached.',
            default => 'Hint: see the error above; it comes directly from the mail server or transport.',
        };
    }
}
