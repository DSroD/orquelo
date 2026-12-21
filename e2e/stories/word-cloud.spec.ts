import { expect, test } from "../support";

test("Word clouds grow after reveal and keep responses scoped to each run", async ({ cast }) => {
  const lecturer = await cast.presenter("Grace");
  await lecturer.signsIn();
  await lecturer.uploadsDeck("Word clouds");
  const multiple = "What comes to mind?";
  const single = "Your favourite concept?";
  await lecturer.addsWordCloud(multiple, true);
  await lecturer.addsWordCloud(single, false);
  await lecturer.startsSession("Class");
  const screen = await cast.screen(await lecturer.screenLink());
  await lecturer.putsOnScreen("QR code");
  const url = await screen.joinUrl();
  const eve = await cast.student(url);
  const max = await cast.student(url);

  await lecturer.opensPoll(multiple);
  await eve.seesPoll(multiple);
  await max.seesPoll(multiple);
  await eve.page.screenshot({ path: test.info().outputPath("word-cloud-phone.png") });
  await eve.submitsWord("  Recursion  ", 1);
  await expect(max.page.getByText("recursion", { exact: true })).toHaveCount(0);
  await expect(screen.page.getByText("recursion", { exact: true })).toHaveCount(0);
  await lecturer.revealsResults();
  const recursion = screen.page.getByRole("listitem", { name: /^recursion, / });
  await expect(recursion).toBeVisible();
  await max.submitsWord("RECURSION", 1);
  await expect(recursion).toHaveAttribute("title", /2/);
  await eve.submitsWord("Lists", 2);
  const lists = screen.page.getByRole("listitem", { name: /^lists, / });
  await expect(lists).toBeVisible();
  const fontSize = (word: typeof lists) => word.evaluate((element) => parseFloat(getComputedStyle(element).fontSize));
  expect(await fontSize(recursion)).toBeGreaterThan(await fontSize(lists));
  for (const [index, word] of ["Functions", "Data definitions", "Abstraction", "Tests", "Templates", "Structural recursion"].entries()) {
    await eve.submitsWord(word, index + 3);
  }
  const cloud = screen.page.getByRole("list", { name: "Word cloud" });
  await expect(cloud.getByText("structural recursion", { exact: true })).toBeVisible();
  await expect(cloud).toBeInViewport({ ratio: 1 });
  await screen.page.screenshot({ path: test.info().outputPath("word-cloud.png") });
  await eve.submitsWord("x".repeat(80), 9);
  await screen.page.setViewportSize({ width: 1024, height: 768 });
  await expect(cloud).toBeInViewport({ ratio: 1 });
  await eve.fitsThePhone();
  await lecturer.closesVoting();
  await eve.seesVotingClosed({ recorded: true, wordCloud: true });

  await lecturer.opensPoll(single);
  await eve.seesPoll(single);
  await eve.submitsWord("Functions", 1);
  await expect(eve.page.getByRole("button", { name: "Submit response" })).toHaveCount(0);
  await lecturer.revealsResults();
  await expect(screen.page.getByText("functions", { exact: true })).toBeVisible();
  await expect(recursion).toHaveCount(0);
});
