<script lang="ts" generics="T">
  import type { Snippet } from "svelte";
  import { useResource } from "../../lib/resource.svelte";

  let { url, content }: { url: string; content: Snippet<[T]> } = $props();
  const result = useResource<T>(() => url);
</script>

{#if result.error}
  <div class="bar">
    <p class="err" role="alert">{result.error}</p>
    <button class="btn sm" onclick={() => result.reload()}>Retry</button>
  </div>
{:else if result.data}
  {@render content(result.data)}
{:else}
  <p class="muted" role="status">Loading analysis…</p>
{/if}
