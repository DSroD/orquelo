<script lang="ts">
  import type { ScreenPollOverlay } from "../lib/types";
  import WordCloud from "./WordCloud.svelte";
  import Qr from "./Qr.svelte";

  let { poll, joinUrl, reportPage }: {
    poll: ScreenPollOverlay; joinUrl: string;
    reportPage?: (open: boolean, page: number, total: number) => (() => void) | void;
  } = $props();
  const words = $derived(poll.options.map((o) => ({ ...o, count: o.count ?? 0 })));
  const shortUrl = $derived(joinUrl.replace(/^https?:\/\//, ""));
  $effect(() => reportPage?.(poll.open, 1, 1));
</script>

<section class="results">
  <h1 dir="auto">{poll.question}</h1>
  <div class="body">
    {#if poll.revealed}<WordCloud options={words} projector />
    {:else}<p>Results will appear when revealed.</p>{/if}
  </div>
  <footer>
    <span>{poll.total_voters} {poll.total_voters === 1 ? "participant" : "participants"} · {poll.open ? "voting open" : "voting closed"}</span>
    {#if !poll.revealed}<span class="join"><Qr url={joinUrl} size={120} /><span class="joinurl">{shortUrl}</span></span>{/if}
  </footer>
</section>

<style>
  .results { position: absolute; inset: 0; background: #151922; color: #fff; display: grid; grid-template-rows: auto minmax(0,1fr) auto; gap: 12px; padding: 24px 4vw; overflow: hidden; }
  h1 { margin: 0; font-size: clamp(24px,4vh,40px); line-height: 1.2; overflow-wrap: anywhere; display: -webkit-box; -webkit-line-clamp: 3; line-clamp: 3; -webkit-box-orient: vertical; overflow: hidden; }
  .body { min-height: 0; }
  .body > p { height: 100%; margin: 0; display: grid; place-items: center; font-size: clamp(1rem,3vh,1.5rem); color: #b9d9ec; }
  footer { font-size: clamp(16px,2.3vh,24px); display: flex; justify-content: space-between; align-items: flex-end; gap: 16px; }
  .join { display: flex; align-items: center; gap: 12px; background: #fff; color: #000; padding: 6px; border-radius: 12px; }
  .join :global(img) { width: clamp(64px,9vh,96px); height: auto; }
  .joinurl { font-weight: 700; font-size: clamp(14px,2vh,20px); overflow-wrap: anywhere; max-width: 22ch; }
</style>
