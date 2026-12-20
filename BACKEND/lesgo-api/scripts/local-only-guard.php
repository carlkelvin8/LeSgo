<?php

/**
 * Guard for local scripts that DELETE or overwrite data (scripts/dev/*).
 *
 * Call lesgo_assert_local_destructive_allowed($app) right after the app is bootstrapped and BEFORE
 * any query. It refuses unless ALL of these hold:
 *   - APP_ENV is local or testing (never production/staging),
 *   - the default database host is loopback (127.0.0.1/localhost/::1), including DATABASE_URL/DB_URL,
 *   - the operator opted in for this run: LESGO_ALLOW_DESTRUCTIVE_LOCAL=yes.
 *
 * Production cleanups are not done with these scripts. They require a reviewed, backed-up,
 * explicitly authorized procedure (see docs/release-runbook.md).
 */

/**
 * Pure check (unit-tested): returns the reasons a destructive run must be refused.
 *
 * @param  array<string, mixed>  $connection  the default database connection config
 * @return list<string>
 */
function lesgo_destructive_guard_problems(string $env, array $connection, ?string $optIn): array
{
    $problems = [];

    if (! in_array($env, ['local', 'testing'], true)) {
        $problems[] = "APP_ENV is '{$env}' (only local/testing allowed)";
    }

    if (($connection['driver'] ?? '') !== 'sqlite') {
        $hosts = [];
        foreach ((array) ($connection['host'] ?? []) as $host) {
            $hosts[] = strtolower((string) $host);
        }
        $url = (string) ($connection['url'] ?? '');
        if ($url !== '') {
            $hosts[] = strtolower((string) parse_url($url, PHP_URL_HOST));
        }
        if ($hosts === []) {
            $problems[] = 'database host is unknown';
        }
        foreach ($hosts as $host) {
            if (! in_array($host, ['127.0.0.1', 'localhost', '::1'], true)) {
                $problems[] = "database host '{$host}' is not loopback";
            }
        }
    }

    if ($optIn !== 'yes') {
        $problems[] = 'LESGO_ALLOW_DESTRUCTIVE_LOCAL=yes is not set for this run';
    }

    return $problems;
}

function lesgo_assert_local_destructive_allowed($app): void
{
    $config = $app['config'];
    $name = (string) $config->get('database.default');

    $problems = lesgo_destructive_guard_problems(
        (string) $config->get('app.env'),
        (array) $config->get("database.connections.{$name}", []),
        getenv('LESGO_ALLOW_DESTRUCTIVE_LOCAL') ?: null,
    );

    if ($problems !== []) {
        fwrite(STDERR, "Refusing to run a destructive script:\n - ".implode("\n - ", $problems)."\n");
        exit(2);
    }
}
