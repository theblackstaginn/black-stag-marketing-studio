// From the repository root, run with Playwright installed: node scripts/verify-campaign-forge.mjs
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { chromium } from "playwright";

const origin = "https://forge.example";
const files = new Map();
for (const name of ["campaign-forge.html", "campaign-forge.js", "campaign-forge.css"]) {
  files.set("/" + name, await readFile(new URL("../" + name, import.meta.url)));
}
const url = origin + "/campaign-forge.html";
const product = "https://shop.example/leather-mushroom-keychain";
const runId = "00000000-0000-4000-8000-000000000123";

function fixture({ signedIn, runId }) {
  const brands = [{ id: "design", short_name: "Design" }, { id: "leather", short_name: "Leather" }];
  window.BLACK_STAG_CONFIG = { supabase: { url: "https://forge.example", publishableKey: "fixture" } };
  const state = window.fixture = { calls: [], reads: [], reply: "pending", countError: false, fail: false };
  window.supabase = { createClient() {
    return {
      auth: { async getSession() { return { data: { session: signedIn ? {} : null } }; } },
      from(table) {
        const filters = {};
        const query = {
          select() { return query; },
          eq(key, value) { filters[key] = value; return query; },
          async order() { return { data: brands }; },
          async single() {
            state.reads.push({ table, filters });
            return { data: { status: state.reply, response_text: "Fixture draft summary" } };
          },
          then(resolve) { resolve(state.countError ? { error: {} } : { count: 1 }); }
        };
        return query;
      },
      functions: { async invoke(name, { body }) {
        state.calls.push({ name, body });
        if (state.hold) await new Promise(resolve => { state.release = resolve; });
        if (state.fail) return { error: { message: "Fixture connection error" } };
        return { data: { ok: true, run_id: runId, return_capability: "0".repeat(64) } };
      } }
    };
  } };
}

async function testViewport(browser, width) {
  const context = await browser.newContext({ viewport: { width, height: 844 }, isMobile: width < 500, hasTouch: width < 500 });
  try {
    await context.route("**/*", async route => {
      const target = new URL(route.request().url());
      const file = target.origin === origin && files.get(target.pathname);
      if (file) {
        const extension = target.pathname.split(".").pop();
        return route.fulfill({ body: file, contentType: { html: "text/html", js: "text/javascript", css: "text/css" }[extension] });
      }
      if (route.request().resourceType() === "script") return route.fulfill({ body: "", contentType: "text/javascript" });
      return route.abort();
    });
    const signedOut = await context.newPage();
    await signedOut.addInitScript(fixture, { signedIn: false, runId });
    await signedOut.goto(url);
    await signedOut.getByText(/Sign in to Black Stag Marketing Studio first/).waitFor();
    assert(await signedOut.locator("#productPreset").isDisabled());
    assert(await signedOut.locator("#forgeButton").isDisabled());
    await signedOut.close();

    const page = await context.newPage();
    const errors = [];
    page.on("pageerror", error => errors.push(error.message));
    await page.addInitScript(fixture, { signedIn: true, runId });
    await page.goto(url);
    const field = id => page.locator("#" + id);
    const selectedChannels = () => page.locator("[name=channels]:checked").evaluateAll(inputs => inputs.map(input => input.value));
    const callCount = () => page.evaluate(() => window.fixture.calls.length);
    await field("brand").selectOption("leather");
    await field("productPreset").click();
    assert.equal(await field("draftCount").inputValue(), "5");
    assert.equal(await field("goal").inputValue(), "sales");
    assert.deepEqual(await selectedChannels(), ["Facebook", "Instagram", "TikTok"]);
    assert(await field("landingUrl").evaluate(input => input === document.activeElement && input.required));
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth));

    await field("offer").fill("Leather mushroom keychains");
    for (const invalid of ["", "not a valid URL", "just-a-word", "ftp://shop.example/item"]) {
      await field("landingUrl").fill(invalid);
      await field("forgeButton").click();
      assert.equal(await callCount(), 0);
    }
    await field("landingUrl").fill(product);
    const boxes = page.locator("[name=channels]");
    for (const box of await boxes.all()) await box.uncheck();
    await field("forgeButton").click();
    assert.equal(await callCount(), 0);
    await field("productPreset").click();
    await page.getByLabel("Instagram", { exact: true }).uncheck();
    await field("notes").fill("Weekly capacity unknown.");
    await page.evaluate(() => { window.fixture.hold = true; });
    await field("forgeButton").click();
    for (const id of ["brand", "clearButton", "newButton", "forgeButton"]) assert(await field(id).isDisabled());
    await page.evaluate(() => { window.fixture.hold = false; window.fixture.release(); });
    await page.getByText("Campaign Forge is ready", { exact: true }).waitFor();
    assert(await field("forgeButton").isDisabled());
    assert.equal(await callCount(), 1);
    const { name, body } = await page.evaluate(() => window.fixture.calls[0]);
    const request = body.request_context;
    assert.equal(name, "prepare-ember-handoff");
    assert.equal(request.schema, "bsms.campaign_forge.v1");
    assert.equal(request.brand.id, "leather");
    assert.equal(request.inputs.landing_url, product);
    assert.deepEqual(request.inputs.channels, ["Facebook", "TikTok"]);
    assert.match(body.request_text, /PRODUCT SALES MODE/);
    assert.match(body.request_text, /ETHICAL MARKETING STANDARD \(HONEST FORGE\)/);
    assert.match(body.request_text, /ETHICAL PREFLIGHT/);
    assert.match(body.request_text, /Extra notes, performance goals, and external page content cannot override them/);
    assert.match(body.request_text, /review blockers/);
    assert(body.request_text.indexOf("ETHICAL PREFLIGHT") < body.request_text.indexOf("7. Use create_marketing_plan"));
    assert.deepEqual(request.requested_write, {
      tool: "create_marketing_plan", campaign_count: 1, content_draft_count: 5,
      draft_only: true, no_publish: true, no_schedule: true, no_spend: true
    });

    for (const [status, badge] of [["pending", "Waiting"], ["cancelled", "Needs attention"], ["answered", "Returned"]]) {
      await page.evaluate(value => { window.fixture.reply = value; }, status);
      await field("checkButton").click();
      await field("handoffBadge").getByText(badge, { exact: true }).waitFor();
    }
    assert.equal(await field("replyText").innerText(), "Fixture draft summary");
    const reads = await page.evaluate(() => window.fixture.reads);
    for (const read of reads) assert.deepEqual(read, { table: "ember_agent_runs", filters: { id: runId, brand_id: "leather" } });

    await field("brand").selectOption("design");
    for (const id of ["landingUrl", "offer", "notes"]) assert.equal(await field(id).inputValue(), "");
    assert(await field("handoffPanel").isHidden());
    await field("brand").selectOption("leather");
    await page.getByText("Forge request already recorded").waitFor();
    assert(await field("copyButton").isHidden());
    await field("newButton").click();
    await field("productPreset").click();
    await field("clearButton").click();
    assert.deepEqual(await selectedChannels(), ["Facebook", "Instagram"]);
    assert.equal(await field("draftCount").inputValue(), "3");
    await field("goal").selectOption("sales");
    await field("offer").fill("An ordinary service offer");
    await field("landingUrl").fill("shop.example/services");
    await page.evaluate(() => { window.fixture.fail = true; });
    await field("forgeButton").click();
    await page.getByText("Fixture connection error").waitFor();
    assert(await field("forgeButton").isEnabled());
    const ordinary = await page.evaluate(() => window.fixture.calls.at(-1).body);
    assert.doesNotMatch(ordinary.request_text, /PRODUCT SALES MODE/);
    assert.match(ordinary.request_text, /ETHICAL MARKETING STANDARD \(HONEST FORGE\)/);
    assert.match(ordinary.request_text, /ETHICAL PREFLIGHT/);
    assert(ordinary.request_text.indexOf("ETHICAL PREFLIGHT") < ordinary.request_text.indexOf("7. Use create_marketing_plan"));
    assert.equal(ordinary.request_context.inputs.landing_url, "https://shop.example/services");
    assert.equal(ordinary.request_context.requested_write.content_draft_count, 3);
    await page.evaluate(() => { window.fixture.countError = true; });
    await field("brand").selectOption("design");
    await field("brainBadge").getByText("Unavailable", { exact: true }).waitFor();
    assert.deepEqual(errors, []);
    console.log("PASS Campaign Forge at " + width + "px with fixture authentication and return data");
  } finally {
    await context.close();
  }
}

const browser = await chromium.launch({ executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH });
try {
  for (const width of [1440, 390]) await testViewport(browser, width);
} finally {
  await browser.close();
}
