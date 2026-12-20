<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('scheduled_payouts', function (Blueprint $table) {
            $table->id();
            $table->foreignId('user_id')->unique()->constrained()->cascadeOnDelete();
            $table->boolean('enabled')->default(false);
            $table->string('frequency', 10)->default('weekly');
            $table->unsignedSmallInteger('weekly_day')->default(1);
            $table->unsignedSmallInteger('monthly_day')->default(1);
            $table->string('time', 5)->default('09:00');
            $table->decimal('threshold', 12, 2)->default(500);
            $table->string('account_provider', 10)->nullable();
            $table->timestampTz('next_run_at')->nullable();
            $table->timestampTz('last_run_at')->nullable();
            $table->string('last_result', 40)->nullable();
            $table->foreignId('last_withdrawal_id')->nullable()->constrained('wallet_withdrawals')->nullOnDelete();
            $table->timestampsTz();
            $table->index(['enabled', 'next_run_at']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('scheduled_payouts');
    }
};
