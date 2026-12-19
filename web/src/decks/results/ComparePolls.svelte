<script lang="ts">
  import type { PollComparisonResults, RunResult } from "../../lib/types";
  import { formatParticipation } from "../../lib/results";
  import AnalysisResult from "./AnalysisResult.svelte";
  import RunSelect from "./RunSelect.svelte";

  let { code, source, runs }: { code: string; source: RunResult; runs: RunResult[] } = $props();
  let open = $state(false);
  let targetId = $state<number | null>(null);
  const target = $derived(runs.find((run) => run.run_id === targetId));
  const url = $derived(target ? `/api/sessions/${code}/results/compare/${source.run_id}/${target.run_id}` : null);

  function axis(options: PollComparisonResults["rows"], run: RunResult) {
    const labels = new Map(run.options.map((o) => [o.id, o.label]));
    return options.flatMap((option, index) => option.voters === 0 ? [] : [{
      ...option, index, label: labels.get(option.option_id) ?? "",
    }]).sort((a, b) => b.voters - a.voters);
  }
</script>

<details class="comparison" name="poll-comparison" bind:open>
  <summary>Compare with another poll</summary>
  {#if open}
    <div class="stack comparison-body">
      <RunSelect label="Other poll" {runs} exclude={source.run_id} bind:value={targetId} />
      {#if url}
        {#key url}
          <AnalysisResult {url} content={compared} />
        {/key}
      {/if}
    </div>
  {/if}
</details>

{#snippet compared(data: PollComparisonResults)}
  {#if data.paired_voters === 0}
    <p class="muted" role="status">No voters answered both polls.</p>
  {:else if target}
    {@const rows = axis(data.rows, source)}
    {@const columns = axis(data.columns, target)}
    <p class="muted data" role="status">
      <strong>{data.paired_voters}</strong> {data.paired_voters === 1 ? "voter answered" : "voters answered"} both polls across the whole session.
    </p>
    <p class="muted matrix-guide" id="compare-guide-{source.run_id}">
      Each cell shows the count and share of the row’s voters who also chose the column answer.
      {#if target.kind === "multi" || target.multiple_responses}Row percentages can add up to more than 100%.{/if}
    </p>
    <!-- svelte-ignore a11y_no_noninteractive_tabindex (Keyboard users need a tab stop to scroll the table.) -->
    <div class="matrix-scroll" role="region" aria-label="Scrollable answer comparison" tabindex="0">
      <table aria-describedby="compare-guide-{source.run_id}">
        <caption class="sr">Answer comparison</caption>
        <thead>
          <tr>
            <th scope="col">This poll</th>
            {#each columns as column (column.option_id)}
              <th scope="col">{@render heading(column.label, column.voters)}</th>
            {/each}
          </tr>
        </thead>
        <tbody>
          {#each rows as row (row.option_id)}
            <tr>
              <th scope="row">{@render heading(row.label, row.voters)}</th>
              {#each columns as column (column.option_id)}
                {@const count = data.counts[row.index][column.index]}
                {@const share = count / row.voters}
                <td class="data" class:match={count > 0} style:--intensity={`${share * 18}%`}>
                  {#if count}
                    <b>{count}</b> · {formatParticipation(share)}
                  {:else}
                    <span class="muted" aria-hidden="true">—</span><span class="sr">0 voters</span>
                  {/if}
                </td>
              {/each}
            </tr>
          {/each}
        </tbody>
      </table>
    </div>
  {/if}
{/snippet}

{#snippet heading(label: string, voters: number)}
  {#if label.length > 60}
    <details class="long-answer">
      <summary><span>{label}</span></summary>
    </details>
  {:else}
    {label}
  {/if}
  <span class="muted data axis-count">{voters} {voters === 1 ? "voter" : "voters"}</span>
{/snippet}

<style>
  .comparison { min-width: 0; }
  .comparison > summary { color: var(--amber); min-height: 32px; width: fit-content; }
  .comparison-body { grid-template-columns: minmax(0, 1fr); border-top: 1px solid var(--line); padding: 12px 0 0; }
  .comparison-body :global(label) { max-width: 46rem; min-width: 0; }
  .comparison-body :global(select) { width: 100%; min-width: 0; }
  summary { cursor: pointer; padding: 6px 0; overflow-wrap: anywhere; }
  .matrix-guide { max-width: 72ch; }
  .matrix-scroll { position: relative; width: fit-content; max-width: 100%; overflow-x: auto; border: 1px solid var(--line); }
  table { border-spacing: 0; font-size: 0.85rem; }
  th, td { padding: 8px 12px; text-align: left; border: solid var(--line); border-width: 0 1px 1px 0; }
  tr > :last-child { border-right: 0; }
  tbody tr:last-child > * { border-bottom: 0; }
  th { max-width: 13rem; overflow-wrap: anywhere; }
  th:has(.long-answer) { min-width: 8.5rem; }
  thead th { vertical-align: bottom; background: var(--bg2); }
  tr > :first-child { position: sticky; inset-inline-start: 0; }
  tbody th { background: var(--bg); }
  td { white-space: nowrap; }
  td.match { background: color-mix(in srgb, var(--cyan) var(--intensity), var(--bg)); }
  .axis-count { display: block; white-space: nowrap; font-weight: 400; }
  .long-answer summary { padding: 0; }
  .long-answer:not([open]) summary span {
    display: -webkit-inline-box; max-width: calc(100% - 1.5em); overflow: hidden;
    vertical-align: top; line-clamp: 2; -webkit-line-clamp: 2; -webkit-box-orient: vertical;
  }
  .muted strong { color: var(--fg); }
  @media (pointer: coarse) {
    .comparison > summary, .long-answer summary, .comparison-body :global(select) { min-height: 44px; }
  }
  @media (max-width: 600px) {
    th { max-width: 10rem; }
  }
</style>
