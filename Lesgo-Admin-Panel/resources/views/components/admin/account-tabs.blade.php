@props(['active', 'counts' => null])

@php
    $admin = auth()->user();
    $counts ??= \App\Models\User::countsByTab(\App\Models\User::query());
    $tabs = [];
    if ($admin->hasAdminPermission('users.view')) {
        $tabs['customers'] = ['Users', 'fa-users', route('admin.users.index', ['tab' => 'customers']), $counts['customers']];
        $tabs['merchants'] = ['Merchants', 'fa-user-tie', route('admin.users.index', ['tab' => 'merchants']), $counts['merchants']];
    }
    if ($admin->hasAdminPermission('partners.view')) {
        $tabs['partners'] = ['Partners', 'fa-store', route('admin.partners.index'), \App\Models\Partner::count()];
    }
    if ($admin->hasAdminPermission('users.view')) {
        $tabs['drivers'] = ['Drivers', 'fa-motorcycle', route('admin.users.index', ['tab' => 'drivers']), $counts['drivers']];
        $tabs['admins'] = ['Admins', 'fa-user-shield', route('admin.users.index', ['tab' => 'admins']), $counts['admins']];
        $tabs['all'] = ['All accounts', 'fa-list', route('admin.users.index', ['tab' => 'all']), $counts['all']];
    }
@endphp

<nav class="account-tabs" aria-label="Account types">
    @foreach($tabs as $key => [$label, $icon, $url, $count])
        <a href="{{ $url }}" class="account-tab {{ $active === $key ? 'is-active' : '' }}" data-tab="{{ $key }}" @if($active === $key) aria-current="page" @endif>
            <i class="fas {{ $icon }}" aria-hidden="true"></i>
            <span>{{ $label }}</span>
            <span class="account-tab-count">{{ number_format($count) }}</span>
        </a>
    @endforeach
</nav>
