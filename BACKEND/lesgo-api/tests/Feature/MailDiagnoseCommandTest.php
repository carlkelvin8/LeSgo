<?php

namespace Tests\Feature;

use Illuminate\Support\Facades\Mail;
use Symfony\Component\Mailer\Exception\TransportException;
use Tests\TestCase;

class MailDiagnoseCommandTest extends TestCase
{
    public function test_reports_smtp_auth_failure_without_printing_the_password(): void
    {
        config([
            'mail.default' => 'smtp',
            'mail.mailers.smtp.host' => 'smtp.gmail.com',
            'mail.mailers.smtp.port' => 465,
            'mail.mailers.smtp.username' => 'sender@example.com',
            'mail.mailers.smtp.password' => 'supersecretapppw',
        ]);
        Mail::shouldReceive('raw')->once()->andThrow(new TransportException(
            'Expected response code "235" but got code "535", with message "535-5.7.8 Username and Password not accepted."'
        ));

        $this->artisan('mail:diagnose', ['to' => 'to@example.com'])
            ->expectsOutputToContain('Username and Password not accepted')
            ->expectsOutputToContain('App Password')
            ->expectsOutputToContain(substr(hash('sha256', 'supersecretapppw'), 0, 8))
            ->doesntExpectOutputToContain('supersecretapppw')
            ->assertFailed();
    }

    public function test_flags_mailers_that_never_deliver(): void
    {
        config(['mail.default' => 'log']);

        $this->artisan('mail:diagnose', ['to' => 'to@example.com'])
            ->expectsOutputToContain('never delivers email')
            ->assertFailed();
    }

    public function test_succeeds_when_the_test_email_is_sent(): void
    {
        config(['mail.default' => 'smtp']);
        Mail::shouldReceive('raw')->once();

        $this->artisan('mail:diagnose', ['to' => 'to@example.com'])
            ->expectsOutputToContain('Sent.')
            ->assertSuccessful();
    }
}
