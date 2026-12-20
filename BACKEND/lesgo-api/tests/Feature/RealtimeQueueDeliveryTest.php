<?php

namespace Tests\Feature;

use App\Events\RealtimeNotificationSent;
use App\Models\RealtimeNotification;
use App\Models\User;
use Tests\TestCase;

class RealtimeQueueDeliveryTest extends TestCase
{
    public function test_queued_notification_events_wait_for_the_commit(): void
    {
        $event = new RealtimeNotificationSent(new RealtimeNotification, new User);

        $this->assertTrue($event->afterCommit ?? false);
    }

    public function test_every_queue_the_api_uses_for_broadcasts_has_a_worker(): void
    {
        $manifests = array_filter(
            ['cloud.yml', 'docker-compose.yml', '.laravel-cloud.yml'],
            fn ($file) => is_file(base_path($file)),
        );

        $workers = [];
        foreach ($manifests as $file) {
            preg_match_all('/queue:work[^\n"]*/', file_get_contents(base_path($file)), $matches);
            foreach ($matches[0] as $command) {
                $workers["{$file}: {$command}"] = $command;
            }
        }

        $this->assertNotEmpty($workers);
        foreach ($workers as $name => $command) {
            $this->assertMatchesRegularExpression('/--queue=\S*\brealtime\b/', $command, $name);
        }
    }
}
