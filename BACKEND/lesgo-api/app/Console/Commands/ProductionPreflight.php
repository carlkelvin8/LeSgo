<?php

namespace App\Console\Commands;

use App\Support\ProductionGuard;
use Illuminate\Console\Command;

class ProductionPreflight extends Command
{
    protected $signature = 'lesgo:preflight';

    protected $description = 'Check that the current environment is safe to run as production (prints problems, never values)';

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
