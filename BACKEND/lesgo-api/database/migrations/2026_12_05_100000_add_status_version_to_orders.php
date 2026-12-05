<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        // Constant default: PostgreSQL adds this without rewriting the table.
        Schema::table('orders', function (Blueprint $table) {
            $table->unsignedBigInteger('status_version')->default(0);
        });
    }

    public function down(): void
    {
        Schema::table('orders', function (Blueprint $table) {
            $table->dropColumn('status_version');
        });
    }
};
