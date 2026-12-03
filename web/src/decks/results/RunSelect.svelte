<script lang="ts">
  import { localTime } from "../../lib/time";
  import type { RunResult } from "../../lib/types";

  let { label, runs, value = $bindable(), exclude }: {
    label: string; runs: RunResult[]; value: number | null; exclude: number;
  } = $props();

  const choices = $derived(runs.map((run, i) => ({
    id: run.run_id,
    text: `Run ${i + 1} · ${run.question} · ${localTime(run.opened_at)}`,
  })));
</script>

<label class="f">
  {label}
  <select bind:value>
    <option value={null}>Choose a poll run</option>
    {#each choices as choice (choice.id)}
      <option value={choice.id} disabled={choice.id === exclude}>{choice.text}</option>
    {/each}
  </select>
</label>
