@extends('admin.layouts.app')
@section('title', 'Partners - LesGo Admin')
@section('header', 'Partners Management')

@section('actions')
<a href="{{ route('admin.partners.create') }}" class="bg-blue-600 hover:bg-blue-700 text-white px-4 py-2 rounded-lg text-sm"><i class="fas fa-plus mr-1"></i> Add Partner</a>
@endsection

@section('content')
<x-admin.account-tabs active="partners" />

<div class="bg-white rounded-xl shadow-sm p-4 mb-6">
    <x-filter-panel action="{{ request()->url() }}">
        <x-filter-input name="search" label="Search" placeholder="Search partners..." />
        <x-filter-input name="status" label="Status" type="select" :options="['' => 'All Status', 'active' => 'Active', 'pending' => 'Pending', 'approved' => 'Approved', 'rejected' => 'Rejected', 'suspended' => 'Suspended']" />
        <x-filter-input name="sort" label="Sort by" type="select" :options="['newest' => 'Newest first', 'oldest' => 'Oldest first', 'name_asc' => 'Name A–Z', 'name_desc' => 'Name Z–A']" />
    </x-filter-panel>
</div>

<form method="POST" action="{{ route('admin.partners.bulk-destroy') }}"
    x-data="{ selected: [] }"
    x-on:submit="if (!confirm(`Permanently delete ${selected.length} selected restaurant(s) and ALL linked riders, orders, payments, menus, and accounts?`)) $event.preventDefault()">
    @csrf @method('DELETE')
<div class="bg-white rounded-xl shadow-sm overflow-hidden">
    <div class="px-6 py-3 border-b bg-gray-50 flex items-center justify-between gap-4">
        <span class="text-sm text-gray-600"><span x-text="selected.length"></span> selected</span>
        <button type="submit" :disabled="selected.length === 0" class="bg-red-600 hover:bg-red-700 disabled:opacity-40 disabled:cursor-not-allowed text-white px-4 py-2 rounded-lg text-sm"><i class="fas fa-trash mr-1"></i> Delete Selected</button>
    </div>
    <div class="overflow-x-auto">
        <table class="responsive-table w-full text-sm">
            <thead class="bg-gray-50 border-b">
                <tr>
                    <th class="px-4 py-3 w-10"><input type="checkbox" aria-label="Select all partners on this page" x-on:change="selected = $event.target.checked ? @js($partners->pluck('id')->map(fn ($id) => (string) $id)->values()) : []"></th>
                    <th class="text-left px-6 py-3 text-gray-500 font-medium">Partner</th>
                    <th class="text-left px-6 py-3 text-gray-500 font-medium">Category</th>
                    <th class="text-left px-6 py-3 text-gray-500 font-medium">Status</th>
                    <th class="text-left px-6 py-3 text-gray-500 font-medium">Rating</th>
                    <th class="text-left px-6 py-3 text-gray-500 font-medium">Open</th>
                    <th class="text-left px-6 py-3 text-gray-500 font-medium">Featured</th>
                    <th class="text-right px-6 py-3 text-gray-500 font-medium">Actions</th>
                </tr>
            </thead>
            <tbody class="divide-y divide-gray-100">
                @forelse($partners as $partner)
                    <tr class="hover:bg-gray-50">
                        <td class="px-4 py-4"><input type="checkbox" name="ids[]" value="{{ $partner->id }}" x-model="selected" aria-label="Select {{ $partner->name }}"></td>
                        <td class="px-6 py-4">
                            <div>
                                <p class="font-medium text-gray-800">{{ $partner->name }}</p>
                                <p class="text-xs text-gray-500">{{ $partner->user?->email ?? 'N/A' }}</p>
                            </div>
                        </td>
                        <td class="px-6 py-4 text-gray-600">{{ $partner->category ?? '-' }}</td>
                        <td class="px-6 py-4">
                            <x-status-badge :status="$partner->status" />
                        </td>
                        <td class="px-6 py-4">{{ $partner->rating }} <i class="fas fa-star text-yellow-400 text-xs"></i></td>
                        <td class="px-6 py-4">{{ $partner->is_open ? 'Yes' : 'No' }}</td>
                        <td class="px-6 py-4">{{ $partner->is_featured ? 'Yes' : 'No' }}</td>
                        <td class="px-6 py-4 text-right">
                            <a href="{{ route('admin.partners.show', $partner) }}" class="text-blue-600 hover:text-blue-800 mr-2"><i class="fas fa-eye"></i></a>
                            <a href="{{ route('admin.partners.edit', $partner) }}" class="text-yellow-600 hover:text-yellow-800 mr-2"><i class="fas fa-edit"></i></a>
                            <button type="button" class="text-red-600 hover:text-red-800" title="Delete partner"
                                x-data
                                x-on:click="$dispatch('confirm-modal', {
                                    title: 'Delete Partner',
                                    message: @js('Permanently delete ' . ($partner->name) . ', its owner account, assigned riders, orders, payments, menu, staff, analytics, and all other linked data? This cannot be undone.'),
                                    confirmText: 'Delete Restaurant & Data',
                                    onConfirm: () => {
                                        const form = document.createElement('form'); form.method = 'POST'; form.action = '{{ route('admin.partners.destroy', $partner) }}';
                                        const token = document.createElement('input'); token.type = 'hidden'; token.name = '_token'; token.value = '{{ csrf_token() }}'; form.appendChild(token);
                                        const method = document.createElement('input'); method.type = 'hidden'; method.name = '_method'; method.value = 'DELETE'; form.appendChild(method);
                                        document.body.appendChild(form); form.submit();
                                    }
                                })"><i class="fas fa-trash"></i></button>
                        </td>
                    </tr>
                @empty
                    <tr><td colspan="8"><x-empty-state icon="fa-store" title="No partners found" description="There are no partners to display." /></td></tr>
                @endforelse
            </tbody>
        </table>
    </div>
    <div class="px-6 py-4 border-t">{{ $partners->links() }}</div>
</div>
</form>
@endsection
