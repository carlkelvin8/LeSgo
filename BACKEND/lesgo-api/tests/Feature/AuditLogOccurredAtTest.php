<?php

namespace Tests\Feature;

use App\Models\AuditLog;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

/** audit_logs.occurred_at has no DB default; writers that omit it (e.g. WriteAuditLogJob) used to fail. */
class AuditLogOccurredAtTest extends TestCase
{
    use RefreshDatabase;

    public function test_writer_that_omits_occurred_at_still_persists_the_entry(): void
    {
        $log = AuditLog::create(['action' => 'example_without_timestamp', 'event_type' => 'test']);

        $this->assertNotNull($log->fresh()->occurred_at);
    }
}
