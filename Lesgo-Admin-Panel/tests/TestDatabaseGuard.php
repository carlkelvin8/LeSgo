<?php

namespace Tests;

use Illuminate\Contracts\Foundation\Application;
use RuntimeException;

/**
 * Refuses to run the test suite against anything but a local/CI database.
 *
 * The developer `.env` points `pgsql` at a real server. If a test run overrides only some DB_*
 * variables (e.g. DB_CONNECTION=pgsql but not DB_HOST / DATABASE_URL), Laravel silently fills the
 * rest from `.env`, and RefreshDatabase would then migrate:fresh that server. This guard makes that
 * impossible: the suite aborts before any connection is opened.
 */
final class TestDatabaseGuard
{
    /** Hosts a test database may live on: loopback, or a CI service container name. */
    private const ALLOWED_HOSTS = ['127.0.0.1', 'localhost', '::1', 'postgres', 'pgsql', 'db', 'database'];

    public static function assertSafe(Application $app): void
    {
        $name = (string) $app['config']->get('database.default');
        $connection = (array) $app['config']->get("database.connections.{$name}", []);
        $driver = (string) ($connection['driver'] ?? '');

        if ($driver === 'sqlite') {
            return; // in-memory or a local file
        }

        // host may be a string or array, and read/write splits carry their own hosts (review L4).
        $hosts = [];
        foreach ([$connection, $connection['read'] ?? [], $connection['write'] ?? []] as $part) {
            foreach ((array) ($part['host'] ?? []) as $host) {
                $hosts[] = (string) $host;
            }
            $url = (string) ($part['url'] ?? '');
            if ($url !== '') {
                $hosts[] = (string) (parse_url($url, PHP_URL_HOST) ?? '');
            }
        }

        foreach ($hosts as $host) {
            if (! in_array(strtolower($host), self::ALLOWED_HOSTS, true)) {
                throw new RuntimeException(
                    "Refusing to run tests against non-local database host for connection [{$name}]. "
                    .'Set DB_HOST (and clear DATABASE_URL/DB_URL) to a local or CI test database.'
                );
            }
        }
    }
}
