<script lang="ts">
  import { percents } from "../../lib/percent";
  import { NONE } from "../../lib/results";
  import type { AnswerFilterResults, ResultOption, RunResult } from "../../lib/types";

  let { run, group, groupSize, selected, choose }: {
    run: RunResult;
    group?: AnswerFilterResults["runs"][number];
    groupSize?: number;
    selected?: number;
    choose?: (option: ResultOption) => void;
  } = $props();

  const rows = $derived.by(() => {
    const groupCounts = new Map(group?.options.map((option) => [option.option_id, option.group_count]));
    const overallShares = percents(run.options.map((o) => o.count), run.total_voters, run.kind);
    const groupShares = percents(run.options.map((o) => groupCounts.get(o.id) ?? 0), group?.group_voters ?? 0, run.kind);
    return run.options.map((option, i) => ({
      option,
      overallShare: overallShares[i],
      count: groupCounts.get(option.id) ?? 0,
      share: group?.group_voters ? groupShares[i] : null,
    })).sort((a, b) => group
      ? b.count - a.count || a.option.idx - b.option.idx
      : b.option.count - a.option.count || a.option.idx - b.option.idx);
  });

  const percent = (share: number | null) => share === null ? NONE : `${share}%`;
  const width = (count: number, total: number) => total ? `${count / total * 100}%` : "0%";
</script>

{#if group}
  <div class="bar between data muted">
    <p>
      {#if group.group_voters === 0}No one in the group answered.
      {:else}{group.group_voters} of {groupSize} in the group answered.{/if}
      {group.overall_voters} answered overall.
    </p>
    <div class="legend" aria-hidden="true">
      <span class="group-key">Group votes</span>
      <span class="other-key">Other votes</span>
    </div>
  </div>
{/if}

<ul class="answers">
  {#each rows as row (row.option.id)}
    <li class="grid" class:filtered={group} class:selected={row.option.id === selected}>
      {#if choose}
        <button type="button" class="answer" aria-pressed={row.option.id === selected} onclick={() => choose?.(row.option)}>
          {row.option.label}
        </button>
      {:else}
        <span class="answer">{row.option.label}</span>
      {/if}
      <div class="value data">
        {#if group}
          <div class="counts">
            <span class="group-count"><b>{row.count}</b> ({percent(row.share)}) <span class="muted">in group</span></span>
            <span aria-hidden="true">/</span>
            <span><b>{row.option.count}</b> ({percent(run.total_voters ? row.overallShare : null)}) <span class="muted">overall</span></span>
          </div>
        {:else}
          <b>{row.option.count}</b> · {percent(run.total_voters ? row.overallShare : null)}
        {/if}
        <div class="track" aria-hidden="true">
          <div class="total-fill" style:width={width(row.option.count, run.total_voters)}>
            {#if group}<div class="group-fill" style:width={width(row.count, row.option.count)}></div>{/if}
          </div>
        </div>
      </div>
    </li>
  {/each}
</ul>

<style>
  .answers { margin: 0; padding: 0; list-style: none; }
  .grid { display: grid; grid-template-columns: minmax(0, 1fr) minmax(7.5ch, 38%); column-gap: 12px; align-items: center; }
  .grid.filtered { grid-template-columns: minmax(0, 1fr) minmax(18ch, 38%); }
  .legend, .counts { display: flex; flex-wrap: wrap; column-gap: 1ch; }
  .legend span::before { content: ""; display: inline-block; width: 0.7em; height: 0.7em; margin-inline-end: 0.5ch; }
  .group-key::before, .group-fill { background: var(--fill); }
  .other-key::before, .total-fill { background: var(--cyan); }
  .group-count { color: var(--amber); }
  li { border-bottom: 1px solid var(--line); padding-inline: 8px; }
  li.selected { background: var(--sel); }
  .answer { font: inherit; text-align: left; color: inherit; overflow-wrap: anywhere; padding: 8px 0; }
  button.answer { background: none; border: 0; min-height: 40px; cursor: pointer; text-decoration: underline; text-decoration-color: var(--line); text-underline-offset: 0.22em; }
  button.answer:hover, button.answer[aria-pressed="true"] { color: var(--amber); text-decoration-color: currentColor; }
  .value { white-space: nowrap; padding-block: 6px; }
  .track { margin-top: 3px; height: 6px; background: var(--line); }
  .total-fill, .group-fill { height: 100%; }
  @media (pointer: coarse) { button.answer { min-height: 44px; } }
</style>
