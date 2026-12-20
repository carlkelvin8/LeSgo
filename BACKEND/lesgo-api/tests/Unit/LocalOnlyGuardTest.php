<?php

namespace Tests\Unit;

use PHPUnit\Framework\TestCase;

/**
 * The guard in front of scripts/dev/* scripts that delete data (e.g. clear_orders_production.php).
 * Pure checks only: no app, no database.
 */
class LocalOnlyGuardTest extends TestCase
{
    protected function setUp(): void
    {
        require_once dirname(__DIR__, 2).'/scripts/local-only-guard.php';
    }

    private function local(): array
    {
        return ['driver' => 'pgsql', 'host' => '127.0.0.1', 'url' => null];
    }

    public function test_allows_only_local_env_loopback_db_and_explicit_opt_in(): void
    {
        $this->assertSame([], lesgo_destructive_guard_problems('local', $this->local(), 'yes'));
    }

    public function test_refuses_production_environment(): void
    {
        $this->assertNotSame([], lesgo_destructive_guard_problems('production', $this->local(), 'yes'));
    }

    public function test_refuses_a_remote_database_even_in_local_env(): void
    {
        $remote = ['driver' => 'pgsql', 'host' => 'db.prod.example.com', 'url' => null];
        $this->assertNotSame([], lesgo_destructive_guard_problems('local', $remote, 'yes'));

        $viaUrl = ['driver' => 'pgsql', 'host' => '127.0.0.1', 'url' => 'pgsql://u:p@prod.example.com:5432/x'];
        $this->assertNotSame([], lesgo_destructive_guard_problems('local', $viaUrl, 'yes'));
    }

    public function test_refuses_without_explicit_opt_in(): void
    {
        $this->assertNotSame([], lesgo_destructive_guard_problems('local', $this->local(), null));
        $this->assertNotSame([], lesgo_destructive_guard_problems('local', $this->local(), 'true'));
    }

    public function test_every_destructive_dev_script_calls_the_guard_before_its_first_query(): void
    {
        $dir = dirname(__DIR__, 2).'/scripts/dev';
        if (! is_dir($dir)) {
            $this->markTestSkipped('scripts/dev is git-ignored and not present in this checkout.');
        }

        $checked = 0;
        foreach (glob($dir.'/*.php') as $file) {
            $src = (string) file_get_contents($file);
            if (! preg_match('/->delete\(|DELETE FROM|TRUNCATE|forceDelete/i', $src)) {
                continue;
            }
            $checked++;
            $guard = strpos($src, 'lesgo_assert_local_destructive_allowed($app)');
            $this->assertNotFalse($guard, basename($file).' deletes data but does not call the guard');
            foreach (['DB::', '::where(', '::query(', '->delete('] as $firstQuery) {
                $pos = strpos($src, $firstQuery);
                if ($pos !== false) {
                    $this->assertLessThan($pos, $guard, basename($file).": guard must run before '{$firstQuery}'");
                }
            }
        }
        $this->assertGreaterThan(0, $checked);
    }
}
