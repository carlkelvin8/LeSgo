<?php

namespace App\Console\Commands;

use App\Support\ProductionGuard;
use Illuminate\Console\Command;

class ProductionPreflight extends Command
{
    protected $signature = 'lesgo-admin:preflight';

    protected $description = 'Check that the environment is safe to run the admin panel in production (prints problems, never values)';

    public function handle(): int
    {
        $problems = ProductionGuard::problems();

        if ($problems === []) {
            $this->info('Preflight passed: no unsafe production settings detected.');

            return self::SUCCESS;
        }

        foreach ($problems as $problem) {
            $this->error($problem);
        }

        return self::FAILURE;
    }
}
