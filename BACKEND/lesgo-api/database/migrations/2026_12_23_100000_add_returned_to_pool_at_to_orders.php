<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        // When the order last became available to riders after being placed: released by the
        // scheduler, paid online, or given up by its rider. Empty means available since created_at.
        // Nullable without a default: PostgreSQL adds this without rewriting the table.
        Schema::table('orders', function (Blueprint $table) {
            $table->timestamp('returned_to_pool_at')->nullable();
        });
    }

    public function down(): void
    {
        Schema::table('orders', function (Blueprint $table) {
            $table->dropColumn('returned_to_pool_at');
        });
    }
};
