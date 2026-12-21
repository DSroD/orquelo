<script lang="ts">
  import { useResource } from "../lib/resource.svelte";
  import { get } from "../lib/api";
  import Crumbs from "../components/Crumbs.svelte";
  import { formatDuration, formatParticipation, formatSeconds, NONE } from "../lib/results";
  import WordCloud from "../components/WordCloud.svelte";
  import { slug } from "../lib/slug";
  import { localDateTime, localTime } from "../lib/time";
  import type { AnswerFilterResults, ResultOption, RunResult, SessionResults } from "../lib/types";
  import ReportAnswers from "./results/ReportAnswers.svelte";
  import ComparePolls from "./results/ComparePolls.svelte";

  let { code }: { code: string } = $props();
  const res = useResource<SessionResults>(() => `/api/sessions/${code}/results`);
  const data = $derived(res.data);
  const error = $derived(res.error);
  type Filter = { run: RunResult; option: ResultOption; number: number };
  let filter = $state.raw<Filter | null>(null);
  let filtered = $state.raw<AnswerFilterResults | null>(null);
  let filterError = $state("");
  const byRunId = $derived(new Map(filtered?.group_size ? filtered.runs.map((run) => [run.run_id, run]) : []));
  const canFilter = $derived(data?.session.ended_at != null && (data.runs.length > 1 || data.runs.some((run) => run.kind === "multi" || run.multiple_responses)));

  async function applyFilter(choice: Filter | null) {
    filter = choice;
    filtered = null;
    filterError = "";
    if (!choice) return;
    try {
      const result = await get<AnswerFilterResults>(`/api/sessions/${code}/results/filter/${choice.run.run_id}/${choice.option.id}`);
      if (filter === choice) filtered = result;
    } catch (e) {
      if (filter === choice) filterError = (e as Error).message;
    }
  }

  function chooseAnswer(run: RunResult, option: ResultOption, number: number) {
    applyFilter(filter?.option.id === option.id ? null : { run, option, number });
  }

  const NOT_RECORDED = "Not recorded for sessions before this feature";
  const num = (n: number | null) => (n === null ? NONE : String(n));
  const summary = $derived(data ? [
    ["Unique voters", String(data.summary.unique_voters), false],
    ["Peak audience", num(data.summary.peak_audience), data.summary.peak_audience === null],
    ["Polls run", String(data.summary.runs), false],
    ["Avg participation", formatParticipation(data.summary.avg_participation), data.summary.avg_participation === null],
    ["Median time to vote", formatSeconds(data.summary.median_seconds_to_vote), data.summary.median_seconds_to_vote === null],
    ["Voters who changed", num(data.summary.changed_voters), data.summary.changed_voters === null],
    ["Answer changes", num(data.summary.changed_votes), data.summary.changed_votes === null],
  ] as [string, string, boolean][] : []);
</script>

<svelte:head><title>Results{data ? ` · ${data.session.label || data.presentation.title}` : ""} · Orquelo</title></svelte:head>

<div class="page">
  {#if res.status === 403}
    <h1>No access to results</h1>
    <p class="muted">The owner of this deck has not given you the results permission.</p>
  {:else if error}
    <p class="err" role="alert">{error}</p>
  {:else if !data}
    <p class="muted">Loading…</p>
  {:else}
    <Crumbs trail={[
      { label: "~ / decks", href: "/decks" },
      { label: slug(data.presentation.title), href: `/decks/${data.presentation.id}` },
      { label: slug(data.session.label || "session"), href: `/sessions/${code}` },
      { label: "results" },
    ]} />
    <header class="bar between head">
      <div class="stack">
        <h1>{data.presentation.title}</h1>
        <p class="muted data">{data.session.label || "Session"} · {localDateTime(data.session.started_at)}</p>
      </div>
      <nav class="bar" aria-label="Downloads">
        <a class="btn sm primary" href="/api/sessions/{code}/results.csv" download>Results CSV</a>
        <a class="btn sm" href="/api/sessions/{code}/export.csv" download>Raw votes CSV</a>
        {#if data.qa.enabled}<a class="btn sm" href="/api/sessions/{code}/qa.csv" download>Q&A CSV</a>{/if}
      </nav>
    </header>

    <section class="stack" aria-labelledby="sum-h">
      <h2 id="sum-h" class="rule">Summary</h2>
      <dl class="kv">
        {#each summary as [name, value, missing] (name)}
          <dt>{name}</dt>
          <dd title={missing ? NOT_RECORDED : undefined}>{value}</dd>
        {/each}
      </dl>
    </section>

    {#if filter}
      <div class="filter-status">
        <div>
          <p>Filtered by <strong>{filter.option.label}</strong> <span class="muted data">· Run {filter.number}</span></p>
          {#if filterError}
            <p class="err" role="alert">{filterError}</p>
          {:else}
            <p class="muted data" role="status">
              {#if filtered}
                {filtered.group_size === 0 ? "No voters chose that answer." :
                  `${filtered.group_size} ${filtered.group_size === 1 ? "voter chose" : "voters chose"} that answer.`}
              {:else}Loading filtered results…{/if}
            </p>
          {/if}
        </div>
        <div class="bar">
          {#if filterError}<button type="button" class="btn sm" onclick={() => applyFilter(filter)}>Retry</button>{/if}
          <button type="button" class="btn sm" onclick={() => applyFilter(null)}>Clear filter</button>
        </div>
      </div>
    {:else if canFilter}
      <p class="muted filter-help">Select an answer to see how those voters answered the polls.</p>
    {/if}

    {#each data.runs as r, i (r.run_id)}
      <section class="stack" aria-labelledby="run{r.run_id}">
        <h2 id="run{r.run_id}" class="rule q">{r.question}</h2>
        <p class="muted data facts">
          <span class="tag">{r.kind}</span>
          {#if r.slide !== null}<span>slide {r.slide}</span>{/if}
          <span>{localTime(r.opened_at)} · {r.closed_at === null ? "open" : formatDuration(r.opened_at, r.closed_at)}</span>
          <span>{r.total_voters} / {num(r.peak_audience)} voted ({formatParticipation(r.participation)})</span>
          <span title={r.median_seconds_to_vote === null ? NOT_RECORDED : undefined}>median {formatSeconds(r.median_seconds_to_vote)}</span>
          <span title={r.changed_voters === null ? NOT_RECORDED : undefined}>changed {num(r.changed_voters)}</span>
        </p>
        {#if r.kind === "word-cloud"}<WordCloud options={r.options} />{/if}
        {#if data.session.ended_at !== null && data.runs.length > 1 && r.total_voters > 0}
          <ComparePolls {code} source={r} runs={data.runs} />
        {/if}
        <ReportAnswers run={r} group={byRunId.get(r.run_id)} groupSize={filtered?.group_size}
          selected={filter?.option.id} choose={canFilter ? (option) => chooseAnswer(r, option, i + 1) : undefined} />
      </section>
    {:else}
      <p class="muted">No polls were run in this session.</p>
    {/each}
    {#if data.qa.enabled}
      <section class="stack" aria-labelledby="qa-results-h">
        <h2 id="qa-results-h" class="rule">Q&A</h2>
        <ol class="questions">
          {#each data.qa.questions as q (q.id)}
            <li class="stack"><p class="muted data">{localTime(q.created_at)} · {q.status}</p><p class="question-text">{q.text}</p></li>
          {:else}<li class="muted">No questions were submitted.</li>{/each}
        </ol>
      </section>
    {/if}
  {/if}
</div>

<style>
  .page { grid-template-columns: minmax(0, 1fr); }
  .questions { list-style: none; margin: 0; padding: 0; }
  .questions li { padding: 16px 0; border-bottom: 1px solid var(--line); }
  .question-text { white-space: pre-wrap; overflow-wrap: anywhere; }
  .facts { display: flex; flex-wrap: wrap; gap: 2px 2ch; font-size: 0.85rem; }
  .rule { align-items: baseline; }
  .rule.q { color: var(--fg); font-weight: 600; }
  .filter-help { padding-top: 8px; border-top: 1px solid var(--line); }
  .filter-status {
    position: sticky; inset-block-start: 0; z-index: 1; background: var(--bg2);
    display: grid; grid-template-columns: minmax(0, 1fr) auto; align-items: start; gap: 8px;
    border-block: 1px solid var(--line); padding: 8px 12px; overflow-wrap: anywhere;
  }
  .filter-status .bar { justify-content: flex-end; }
  .filter-status .btn { white-space: nowrap; }
  .filter-status strong { color: var(--amber); }
  @media (max-width: 480px) { .filter-status .bar { flex-direction: column-reverse; align-items: flex-end; } }
</style>
