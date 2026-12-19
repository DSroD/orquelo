import { afterEach, expect, it, vi } from "vitest";
import { render, screen, within } from "@testing-library/svelte";
import userEvent from "@testing-library/user-event";
import Results from "./Results.svelte";
import { deferred, failure, fixture, stubFetch } from "../test/net";
import type { AnswerFilterResults, AudienceSnapshot, PollComparisonResults, SessionResults } from "../lib/types";

afterEach(() => vi.unstubAllGlobals());

it("includes Q&A history and its own CSV download alongside poll results", async () => {
  const questions = fixture<AudienceSnapshot>("audience-qa").qa.questions;
  stubFetch(() => ({ ...fixture<SessionResults>("results"), qa: { enabled: true, questions } }));
  render(Results, { code: "abcde23456" });
  expect(await screen.findByRole("heading", { name: "Q&A" })).toBeTruthy();
  expect(screen.getByText(questions[0].text)).toBeTruthy();
  expect(screen.getByRole("link", { name: "Q&A CSV" }).getAttribute("href")).toBe("/api/sessions/abcde23456/qa.csv");
  expect(screen.getByRole("link", { name: "Results CSV" })).toBeTruthy();
});

it("ranks answers by votes and keeps authored order for ties", async () => {
  const report = fixture<SessionResults>("results");
  report.runs[0].options[0].count = report.runs[0].options[2].count;
  stubFetch(() => report);
  render(Results, { code: "abcde23456" });
  const poll = await screen.findByRole("region", { name: "Which are pure functions?" });
  expect(within(poll).getAllByRole("button").map((answer) => answer.textContent?.trim()))
    .toEqual(["square", "string-append", "random"]);
  const second = screen.getByRole("region", { name: "Is (random 10) pure?" });
  expect(within(second).getAllByRole("button")[0].textContent).toContain("no");
});

it("filters in place, showing co-selections in the source and group counts in the other poll", async () => {
  const user = userEvent.setup();
  const report = fixture<SessionResults>("results");
  const selected = fixture<AnswerFilterResults>("answer-filter-results");
  selected.runs.unshift({
    run_id: 12, group_voters: 5, overall_voters: 27,
    options: [
      { option_id: 101, group_count: 5, overall_count: 21 },
      { option_id: 102, group_count: 0, overall_count: 3 },
      { option_id: 103, group_count: 3, overall_count: 18 },
    ],
  });
  const pending = deferred<AnswerFilterResults>();
  const { calls } = stubFetch(({ url }) => url.endsWith("/12/101") ? selected :
    url.endsWith("/12/102") ? pending.promise : report);
  render(Results, { code: "abcde23456" });
  const source = await screen.findByRole("region", { name: "Which are pure functions?" });
  const target = screen.getByRole("region", { name: "Is (random 10) pure?" });
  const square = within(source).getByRole("button", { name: "square" });
  await user.click(square);
  expect(await within(source).findByText(/5 of 5 in the group answered/)).toBeTruthy();
  expect(within(target).getByText(/3 of 5 in the group answered/)).toBeTruthy();
  expect(within(source).getByRole("button", { name: "square" })).toBe(square);
  expect(square.getAttribute("aria-pressed")).toBe("true");
  const coSelection = within(source).getByRole("button", { name: "string-append" }).closest("li")!;
  expect(coSelection.textContent).toMatch(/3 \(60%\) in group\s*\/\s*18 \(67%\) overall/);
  expect(coSelection.querySelectorAll(".track")).toHaveLength(1);
  const overallFill = coSelection.querySelector<HTMLElement>(".total-fill")!;
  const groupFill = overallFill.querySelector<HTMLElement>(".group-fill")!;
  expect(parseFloat(overallFill.style.width)).toBeCloseTo(18 / 27 * 100);
  expect(parseFloat(groupFill.style.width)).toBeCloseTo(3 / 18 * 100);
  await user.click(within(source).getByRole("button", { name: "random" }));
  expect(within(target).queryByText(/in the group/)).toBeNull();
  expect(screen.getByRole("status").textContent).toContain("Loading filtered results");
  await user.click(screen.getByRole("button", { name: "Clear filter" }));
  pending.resolve({ group_size: 0, runs: [] });
  expect(screen.queryByText("No voters chose that answer.")).toBeNull();
  expect(within(source).getByRole("button", { name: "random" }).getAttribute("aria-pressed")).toBe("false");
  expect(calls.map((call) => call.url)).toContain("/api/sessions/abcde23456/results/filter/12/102");
});

it("starts a comparison from one poll and removes empty axes without shifting the cells", async () => {
  const user = userEvent.setup();
  const report = fixture<SessionResults>("results");
  report.runs[1].options.push({ id: 106, idx: 2, label: "Never selected", count: 0 });
  const comparison = fixture<PollComparisonResults>("poll-comparison-results");
  comparison.rows.push({ option_id: 103, voters: 0 });
  comparison.counts.push([0, 0]);
  comparison.columns.push({ option_id: 106, voters: 0 });
  comparison.counts.forEach((row) => row.push(0));
  let requests = 0;
  stubFetch(({ url }) => url.endsWith("/compare/12/13")
    ? (++requests === 1 ? failure(500, { message: "Analysis unavailable" }) : comparison)
    : report);
  render(Results, { code: "abcde23456" });
  const source = await screen.findByRole("region", { name: "Which are pure functions?" });
  const disclosure = within(source).getByText("Compare with another poll");
  await user.click(disclosure);
  const target = await within(source).findByLabelText("Other poll");
  expect(within(target).getByRole("option", { name: /Which are pure functions/ }).hasAttribute("disabled")).toBe(true);
  await user.selectOptions(target, within(target).getByRole("option", { name: /Is \(random 10\) pure/ }));
  expect(await within(source).findByRole("alert")).toBeTruthy();
  await user.click(within(source).getByRole("button", { name: "Retry" }));
  expect((await within(source).findByRole("status")).textContent).toContain("4 voters answered both polls");
  const table = within(source).getByRole("table", { name: "Answer comparison" });
  expect(within(table).queryByText("string-append")).toBeNull();
  expect(within(table).queryByText("Never selected")).toBeNull();
  expect(within(table).getAllByRole("columnheader")[1].textContent).toContain("no");
  const [, square, random] = within(table).getAllByRole("row");
  expect(within(square).getAllByRole("cell").map((cell) => cell.textContent?.trim())).toEqual(["3 · 100%", "1 · 33%"]);
  expect(within(random).getAllByRole("cell").map((cell) => cell.textContent?.trim())).toEqual(["—0 voters", "1 · 100%"]);
});

it("keeps live sessions on the existing read-only overview", async () => {
  const report = fixture<SessionResults>("results");
  report.session.ended_at = null;
  stubFetch(() => report);
  render(Results, { code: "abcde23456" });
  expect(await screen.findByRole("heading", { name: "Summary" })).toBeTruthy();
  expect(screen.queryByRole("button", { name: "square" })).toBeNull();
  expect(screen.queryByText("Compare with another poll")).toBeNull();
});
