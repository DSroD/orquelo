import { render, screen } from "@testing-library/svelte";
import { expect, it } from "vitest";
import ProjectorWordCloud from "./ProjectorWordCloud.svelte";
import type { ScreenPollOverlay } from "../lib/types";

const poll: ScreenPollOverlay = {
  type: "poll", run_id: 1, question: "Favourite language?", kind: "word-cloud", open: true, revealed: false,
  total_voters: 0, options: [],
};
const joinUrl = "https://example.com/join";

it("hides responses until revealed and updates frequency sizes live", async () => {
  const view = render(ProjectorWordCloud, { poll, joinUrl });
  expect(screen.queryByRole("list", { name: "Word cloud" })).toBeNull();
  expect(screen.getByText("Results will appear when revealed.")).toBeTruthy();
  const revealed = { ...poll, revealed: true, total_voters: 2, options: [{ id: 1, label: "racket", count: 2 }, { id: 2, label: "scheme", count: 1 }] };
  await view.rerender({ poll: revealed, joinUrl });
  const racket = (await screen.findByText("racket")).closest("li")!;
  const scheme = screen.getByText("scheme").closest("li")!;
  expect(racket.getAttribute("title")).toBe("2 responses");
  expect(Number(racket.style.getPropertyValue("--weight"))).toBeGreaterThan(Number(scheme.style.getPropertyValue("--weight")));
  await view.rerender({ poll: { ...revealed, options: [{ id: 1, label: "racket", count: 2 }, { id: 2, label: "scheme", count: 3 }] }, joinUrl });
  expect(await screen.findByTitle("3 responses")).toBe(scheme);
  expect(Number(scheme.style.getPropertyValue("--weight"))).toBeGreaterThan(Number(racket.style.getPropertyValue("--weight")));
});

it("bounds the displayed cloud and explains omitted responses", async () => {
  const options = Array.from({ length: 60 }, (_, i) => ({ id: i, label: `word ${i}`, count: i + 1 }));
  render(ProjectorWordCloud, { poll: { ...poll, revealed: true, total_voters: 60, options }, joinUrl });
  expect(await screen.findByText("30 of 60 distinct responses shown")).toBeTruthy();
  expect(screen.getAllByRole("listitem")).toHaveLength(30);
  expect(screen.queryByText("word 0")).toBeNull();
  expect(screen.getByText("word 59")).toBeTruthy();
});
