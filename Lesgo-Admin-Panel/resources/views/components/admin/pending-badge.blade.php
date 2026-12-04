@props(['key', 'summary'])

@php
    $count = collect($summary['items'])->firstWhere('key', $key)['count'] ?? 0;
@endphp

<span class="pending-badge" data-pending-badge="{{ $key }}" aria-label="{{ $count }} unresolved" @if($count === 0) hidden @endif>{{ $count > 99 ? '99+' : $count }}</span>
