<?php

namespace App\Support;

use Illuminate\Support\Facades\DB;
use InvalidArgumentException;

/**
 * Portable SQL date-part expressions.
 *
 * Production runs PostgreSQL, where MySQL's HOUR(), YEAR(), MONTH() and YEARWEEK() do not exist
 * (the query fails with "function hour(timestamp) does not exist"). Tests run on SQLite. Every raw
 * date-part expression must therefore come from here instead of being written inline.
 *
 * Column names are validated (letters, digits, underscore, optional table prefix) because they are
 * interpolated into SQL; never pass user input.
 */
final class SqlDate
{
    public static function hour(string $column, ?string $driver = null): string
    {
        $c = self::column($column);

        return match (self::driver($driver)) {
            'pgsql' => "CAST(EXTRACT(HOUR FROM {$c}) AS INTEGER)",
            'sqlite' => "CAST(strftime('%H', {$c}) AS INTEGER)",
            'sqlsrv' => "DATEPART(HOUR, {$c})",
            default => "HOUR({$c})",
        };
    }

    public static function year(string $column, ?string $driver = null): string
    {
        $c = self::column($column);

        return match (self::driver($driver)) {
            'pgsql' => "CAST(EXTRACT(YEAR FROM {$c}) AS INTEGER)",
            'sqlite' => "CAST(strftime('%Y', {$c}) AS INTEGER)",
            'sqlsrv' => "DATEPART(YEAR, {$c})",
            default => "YEAR({$c})",
        };
    }

    public static function month(string $column, ?string $driver = null): string
    {
        $c = self::column($column);

        return match (self::driver($driver)) {
            'pgsql' => "CAST(EXTRACT(MONTH FROM {$c}) AS INTEGER)",
            'sqlite' => "CAST(strftime('%m', {$c}) AS INTEGER)",
            'sqlsrv' => "DATEPART(MONTH, {$c})",
            default => "MONTH({$c})",
        };
    }

    /**
     * Year+week as an integer like 202648, for grouping weekly reports.
     * PostgreSQL uses the ISO week (weeks start Monday); MySQL's YEARWEEK() default mode starts
     * weeks on Sunday, so week boundaries can differ by a day between the two engines.
     */
    public static function yearWeek(string $column, ?string $driver = null): string
    {
        $c = self::column($column);

        return match (self::driver($driver)) {
            'pgsql' => "CAST(to_char({$c}, 'IYYYIW') AS INTEGER)",
            'sqlite' => "CAST(strftime('%Y%W', {$c}) AS INTEGER)",
            'sqlsrv' => "(DATEPART(YEAR, {$c}) * 100 + DATEPART(ISO_WEEK, {$c}))",
            default => "YEARWEEK({$c})",
        };
    }

    private static function driver(?string $driver): string
    {
        return $driver ?? DB::connection()->getDriverName();
    }

    private static function column(string $column): string
    {
        if (! preg_match('/^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)?$/', $column)) {
            throw new InvalidArgumentException('Invalid column name for a date expression.');
        }

        return $column;
    }
}
