@props(['summary', 'showPopup' => false])

@if(count($summary['items']) > 0)
<div class="pending-banner mx-4 sm:mx-6 mt-4" data-pending-banner role="status" @if($summary['total'] === 0) hidden @endif>
    <div class="flex items-start gap-3">
        <span class="pending-banner-icon" aria-hidden="true"><i class="fas fa-bell"></i></span>
        <div class="min-w-0 flex-1">
            <p class="pending-banner-title">
                You have <strong data-pending-total>{{ $summary['total'] }}</strong> unresolved <span data-pending-noun>{{ $summary['total'] === 1 ? 'item' : 'items' }}</span> that need attention
            </p>
            <div class="mt-2 flex flex-wrap gap-2">
                @foreach($summary['items'] as $item)
                    <a href="{{ $item['url'] }}" class="pending-chip" data-pending-chip="{{ $item['key'] }}" @if($item['count'] === 0) hidden @endif>
                        <i class="fas {{ $item['icon'] }}" aria-hidden="true"></i>
                        <span class="pending-chip-count" data-pending-count>{{ $item['count'] }}</span>
                        <span class="font-semibold">{{ $item['label'] }}</span>
                        <span class="pending-chip-detail" data-pending-detail>{{ implode(' · ', array_filter([$item['detail'], $item['oldest']])) }}</span>
                        <i class="fas fa-arrow-right text-xs" aria-hidden="true"></i>
                    </a>
                @endforeach
            </div>
        </div>
    </div>
</div>

@if($showPopup && $summary['total'] > 0)
<div x-data="{ open: true }" x-show="open" x-cloak @keydown.escape.window="open = false" class="pending-popup-backdrop" data-pending-popup>
    <div class="pending-popup" role="dialog" aria-modal="true" aria-labelledby="pending-popup-title" @click.outside="open = false">
        <div class="flex items-center gap-3">
            <span class="pending-banner-icon" aria-hidden="true"><i class="fas fa-bell"></i></span>
            <h2 id="pending-popup-title" class="text-lg font-bold">Unresolved items waiting for you</h2>
        </div>
        <div class="mt-4 space-y-2">
            @foreach($summary['items'] as $item)
                @continue($item['count'] === 0)
                <a href="{{ $item['url'] }}" class="pending-chip pending-chip-block">
                    <i class="fas {{ $item['icon'] }} w-5" aria-hidden="true"></i>
                    <span class="pending-chip-count">{{ $item['count'] }}</span>
                    <span class="min-w-0 flex-1">
                        <span class="block font-semibold">{{ $item['label'] }}</span>
                        <span class="pending-chip-detail block">{{ implode(' · ', array_filter([$item['detail'], $item['oldest']])) }}</span>
                    </span>
                    <i class="fas fa-arrow-right text-xs" aria-hidden="true"></i>
                </a>
            @endforeach
        </div>
        <button type="button" @click="open = false" class="mt-5 w-full rounded-lg bg-blue-600 px-4 py-2 text-sm font-semibold text-white hover:bg-blue-700">Got it</button>
    </div>
</div>
@endif

<div class="pending-toast" data-pending-toast role="alert" hidden></div>

<script>
(() => {
    const endpoint = @json(route('admin.pending-work'));
    const baseTitle = document.title;
    const POLL_MS = 60000;
    const IDLE_LIMIT_MS = 15 * 60000;
    let counts = @json((object) collect($summary['items'])->pluck('count', 'key')->all());
    let lastInput = Date.now();
    let lastPoll = Date.now();
    let busy = false;
    let timer = null;
    let toastTimer = null;

    const setTitle = (total) => { document.title = total > 0 ? `(${total}) ${baseTitle}` : baseTitle; };
    const capped = (n) => (n > 99 ? '99+' : String(n));

    const render = (summary) => {
        const banner = document.querySelector('[data-pending-banner]');
        if (banner) {
            banner.hidden = summary.total === 0;
            banner.querySelector('[data-pending-total]').textContent = summary.total;
            banner.querySelector('[data-pending-noun]').textContent = summary.total === 1 ? 'item' : 'items';
        }
        summary.items.forEach((item) => {
            const chip = document.querySelector(`[data-pending-chip="${item.key}"]`);
            if (chip) {
                chip.hidden = item.count === 0;
                chip.querySelector('[data-pending-count]').textContent = item.count;
                chip.querySelector('[data-pending-detail]').textContent = [item.detail, item.oldest].filter(Boolean).join(' · ');
            }
            document.querySelectorAll(`[data-pending-badge="${item.key}"]`).forEach((badge) => {
                badge.hidden = item.count === 0;
                badge.textContent = capped(item.count);
                badge.setAttribute('aria-label', `${item.count} unresolved`);
            });
        });
        setTitle(summary.total);
    };

    const announce = (items) => {
        const toast = document.querySelector('[data-pending-toast]');
        if (!toast || items.length === 0) return;
        toast.replaceChildren(...items.map((item) => {
            const link = document.createElement('a');
            link.href = item.url;
            link.textContent = `${item.label}: ${item.added} new. View`;
            return link;
        }));
        toast.hidden = false;
        clearTimeout(toastTimer);
        toastTimer = setTimeout(() => { toast.hidden = true; }, 15000);
    };

    const poll = async () => {
        // An unattended tab stops asking, so it cannot keep the session alive.
        if (busy || document.hidden || Date.now() - lastInput > IDLE_LIMIT_MS) return;
        busy = true;
        lastPoll = Date.now();
        try {
            const response = await fetch(endpoint, { headers: { Accept: 'application/json', 'X-Requested-With': 'XMLHttpRequest' }, credentials: 'same-origin' });
            if (response.status === 401 || response.status === 403 || response.redirected) { clearInterval(timer); return; }
            if (!response.ok) return;
            const summary = await response.json();
            const added = summary.items
                .filter((item) => item.count > (counts[item.key] ?? item.count))
                .map((item) => ({ ...item, added: item.count - counts[item.key] }));
            summary.items.forEach((item) => { counts[item.key] = item.count; });
            render(summary);
            announce(added);
        } catch (error) {
            // Offline for a moment: the next round tries again.
        } finally {
            busy = false;
        }
    };

    const wake = () => {
        const wasIdle = Date.now() - lastInput > IDLE_LIMIT_MS;
        lastInput = Date.now();
        if (wasIdle) poll();
    };
    ['pointerdown', 'keydown', 'mousemove', 'scroll', 'touchstart'].forEach((name) => window.addEventListener(name, wake, { passive: true }));
    document.addEventListener('visibilitychange', () => { if (!document.hidden && Date.now() - lastPoll > 15000) { lastInput = Date.now(); poll(); } });
    timer = setInterval(poll, POLL_MS);
    setTitle({{ (int) $summary['total'] }});
})();
</script>
@endif
