<script lang="ts">
  import { tick, untrack } from "svelte";
  import type { CountedOption } from "../lib/types";
  import { fitScale } from "../lib/fit";

  let { options, projector = false }: { options: CountedOption[]; projector?: boolean } = $props();
  const maximumWords = 30;
  const ranked = $derived(options.filter((o) => o.count > 0).sort((a, b) => b.count - a.count || a.id - b.id));
  const maximum = $derived(ranked[0]?.count ?? 1);
  let limit = $state(maximumWords);
  const words = $derived(ranked.slice(0, limit).sort((a, b) => a.id - b.id));
  let root: HTMLDivElement;
  let box: HTMLDivElement;
  let list = $state<HTMLUListElement>();
  let generation = 0;

  async function fit() {
    const current = ++generation;
    limit = Math.min(maximumWords, ranked.length);
    await tick();
    const content = list;
    if (!box?.clientHeight || !content || current !== generation) return;
    while (current === generation) {
      fitScale((scale) => {
        box.style.setProperty("--scale", String(scale));
        return { scrollHeight: content.scrollHeight, clientHeight: box.clientHeight };
      });
      if (content.scrollHeight <= box.clientHeight || limit <= 1) return;
      limit--;
      await tick();
    }
  }

  $effect(() => {
    if (!projector) return;
    ranked;
    untrack(() => { void fit(); });
  });
  $effect(() => {
    if (!projector) return;
    const observer = new ResizeObserver(() => { void fit(); });
    observer.observe(root);
    return () => { generation++; observer.disconnect(); };
  });
</script>

<div class="cloud" class:projector bind:this={root}>
  <div class="viewport" bind:this={box}>
    {#if ranked.length}
      <ul aria-label="Word cloud" bind:this={list}>
        {#each words as word (word.id)}
          <li class:leading={word.count === maximum} style:--weight={0.25 + 0.75 * Math.sqrt(word.count / maximum)} dir="auto"
            aria-label={`${word.label}, ${word.count} ${word.count === 1 ? "response" : "responses"}`}
            title={`${word.count} ${word.count === 1 ? "response" : "responses"}`}>
            <span>{word.label}</span>{#if !projector}<small aria-hidden="true"> {word.count}</small>{/if}
          </li>
        {/each}
      </ul>
    {:else}
      <p class="empty">No responses yet</p>
    {/if}
  </div>
  {#if projector || ranked.length > words.length}<p class="summary">{#if ranked.length > words.length}{words.length} of {ranked.length} distinct responses shown{/if}</p>{/if}
</div>

<style>
  .cloud { display: grid; min-width: 0; gap: 8px; }
  .viewport { --scale: 1; min-height: 0; display: flex; align-items: center; justify-content: center; }
  ul { display: flex; flex-wrap: wrap; justify-content: center; align-items: center; align-content: center; width: 100%; list-style: none; padding: 0; margin: 0; gap: 0.35em 0.65em; color: var(--cyan, #b9d9ec); }
  li { max-width: 100%; overflow-wrap: anywhere; text-align: center; font-weight: 600; font-size: calc(2.2rem * var(--weight)); line-height: 1.15; }
  small { font-size: 0.85rem; color: var(--dim); }
  .empty, .summary { text-align: center; margin: 0; color: var(--dim, #b9d9ec); }
  .summary { font-size: 0.85em; }
  .projector { height: 100%; min-height: 0; grid-template-rows: minmax(0, 1fr) auto; }
  .projector ul, .projector .summary, .projector .empty { color: #b9d9ec; }
  .projector ul { gap: calc(clamp(10px, 2.5vmin, 28px) * var(--scale)) calc(clamp(14px, 4vmin, 44px) * var(--scale)); }
  .projector .viewport { overflow: hidden; }
  .projector li { font-size: calc(clamp(2rem, 10vmin, 6rem) * var(--scale) * var(--weight)); }
  .projector li.leading { color: #fff; }
  .projector .empty { font-size: clamp(1rem, 3vh, 1.5rem); }
  .projector .summary { min-height: 1.4em; }
</style>
