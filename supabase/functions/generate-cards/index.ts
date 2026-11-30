// Supabase Edge Function: generate-cards
// Writes fresh conversation cards for one deck using an OpenAI-compatible LLM,
// saves them to public.cards, and returns them to the app.
//
// Deploy:
//   supabase functions deploy generate-cards
//   supabase secrets set LLM_API_KEY=sk-... LLM_MODEL=<model> LLM_BASE_URL=<base url>
//
// Defaults point at Sarvam AI's chat completions endpoint. Any provider that
// speaks the OpenAI /chat/completions shape works — set LLM_BASE_URL + LLM_MODEL.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const LLM_BASE_URL = (Deno.env.get("LLM_BASE_URL") || "https://api.sarvam.ai/v1").replace(/\/$/, "");
const LLM_MODEL = Deno.env.get("LLM_MODEL") || "sarvam-m";
const LLM_API_KEY = Deno.env.get("LLM_API_KEY") || Deno.env.get("SARVAM_API_KEY") || "";

const THEMES = ["economy", "fun", "sports", "local", "other"];

const CATEGORY_BRIEF: Record<string, string> = {
  "school-parents":
    "Parents at his son's school in Melbourne. They meet at drop-off, pickup, sports days and the class WhatsApp group. Kids are primary-school age.",
  "tennis-parents":
    "Parents at his son's tennis squad/club in Melbourne. They meet courtside at 7am sessions, pennant weekends and club socials. Australia, so the Australian Open matters.",
  "basketball-parents":
    "Parents at his son's basketball club in Melbourne. They meet at Saturday morning domestic games, rep-team training and stadium car parks. NBL and NBA both get talked about.",
  "india-melbourne":
    "Indian friends who also live in Melbourne — families who moved from India. Shared ground: festivals, food, cricket, kids' language, parents visiting, property and rates.",
  "office-australians":
    "Colleagues and Australian friends — work mates, neighbours, BBQ and pub people. Shared ground: footy, cricket, coffee, commute, leave, long weekends, cost of living.",
  "someone-new":
    "A complete stranger — at a party, a school event, a queue, a networking thing. He knows nothing about them, so openers must work on anyone and invite them to talk.",
};

const SYSTEM_PROMPT = `You write short, spoken conversation openers for a man in Melbourne, Australia, who is good at listening but freezes when a conversation starts.

You will be given one social setting and must return fresh openers for it.

Rules for every card:
- "hook": 3-6 words, a label for the card, title case, no full stop. Not a question.
- "opener": ONE line he can actually say out loud, max 20 words. Sound like a person, not a brochure. Use contractions. No "As a parent, ..." framing, no compliments about appearance, no flattery, no jokes at anyone's expense.
- "followups": exactly 2 short follow-up questions (max 12 words each) that keep the other person talking.
- Be specific to the setting. "How's school going?" is banned — it is too generic. Name the real moment: the 3:15 gate, the car park at 7:40, the book list, the coffee queue.
- Themes: economy = everyday money (groceries, rates, fees, commute, cost of living, leave) — keep it light and never ask about income, salary or savings; fun = food, films, festivals, weekends, hobbies; sports = the sport that fits this group; local = what is happening around Melbourne right now or nearby places to go; other = kids, work, language, books, anything else.
- Never ask about politics, religion, health, weight, marital status, or someone's background/where they are "really" from.
- No two cards may share the same angle.
- British/Australian spelling.

Return ONLY a JSON array, no prose, no code fences:
[{"theme":"economy|fun|sports|local|other","audience":"any|men|women","hook":"...","opener":"...","followups":["...","..."]}]

"audience" is "any" unless the card only makes sense when speaking to a man ("men") or a woman ("women").`;

async function callLLM(userPrompt: string): Promise<string> {
  const res = await fetch(`${LLM_BASE_URL}/chat/completions`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${LLM_API_KEY}`,
    },
    body: JSON.stringify({
      model: LLM_MODEL,
      temperature: 0.9,
      messages: [
        { role: "system", content: SYSTEM_PROMPT },
        { role: "user", content: userPrompt },
      ],
    }),
  });
  const text = await res.text();
  if (!res.ok) {
    // Surface the provider's own words — a wrong model name or a bad key is
    // the usual cause and the message says which.
    throw new Error(`LLM ${res.status}: ${text.slice(0, 400)}`);
  }
  const data = JSON.parse(text);
  const content = data?.choices?.[0]?.message?.content;
  if (!content) throw new Error("LLM returned no content: " + text.slice(0, 300));
  return content;
}

function parseCards(raw: string) {
  const cleaned = raw.replace(/```json/gi, "").replace(/```/g, "").trim();
  const start = cleaned.indexOf("[");
  const end = cleaned.lastIndexOf("]");
  if (start === -1 || end === -1) throw new Error("No JSON array in model output");
  const arr = JSON.parse(cleaned.slice(start, end + 1));
  return (Array.isArray(arr) ? arr : [])
    .filter((c) => c && c.hook && c.opener)
    .map((c) => ({
      theme: THEMES.includes(c.theme) ? c.theme : "other",
      audience: ["any", "men", "women"].includes(c.audience) ? c.audience : "any",
      hook: String(c.hook).slice(0, 80),
      opener: String(c.opener).slice(0, 240),
      followups: (Array.isArray(c.followups) ? c.followups : []).slice(0, 3).map((f: unknown) => String(f).slice(0, 120)),
    }));
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Use POST" }), {
      status: 405, headers: { ...CORS, "Content-Type": "application/json" },
    });
  }

  try {
    const body = await req.json().catch(() => ({}));

    // setup check: reports what the function has, without calling the model
    if (body.ping === true) {
      return new Response(JSON.stringify({ ok: true, key: !!LLM_API_KEY, model: LLM_MODEL, base: LLM_BASE_URL }), {
        headers: { ...CORS, "Content-Type": "application/json" },
      });
    }

    if (!LLM_API_KEY) throw new Error("LLM_API_KEY is not set. Run: supabase secrets set LLM_API_KEY=...");
    const slug: string = body.category_slug || "someone-new";
    const name: string = body.category_name || slug;
    const audience: string = ["any", "men", "women"].includes(body.audience) ? body.audience : "any";
    const location: string = body.location || "Melbourne";
    const count = Math.min(Math.max(Number(body.count) || 10, 4), 20);
    const person = body.person && typeof body.person === "object" ? body.person : null;
    const hasPerson = !!person && !!(person.name || person.background || person.last_met || person.last_topic);

    const today = new Date().toISOString().slice(0, 10);
    const audienceLine =
      audience === "men" ? "He is talking to a man." :
      audience === "women" ? "He is talking to a woman." :
      "He may be talking to anyone.";

    const personBlock = hasPerson
      ? `
He is about to meet ${person.name || "someone"} again.
Their background: ${person.background || "not known"}.
They last met at: ${person.last_met || "not known"}.
Last time they spoke about: ${person.last_topic || "not known"}.
Write the first 3 cards to pick that last conversation or their background up naturally, the way a friend would — not an interviewer. Use their name at most once across all cards.`
      : "";

    const userPrompt = `Setting: ${name}
Who these people are: ${CATEGORY_BRIEF[slug] || "People he meets socially."}
${audienceLine}
Location: ${location}, Australia. Today is ${today}.${personBlock}
Write ${count} cards. Spread them across the five themes (at least one each of economy, fun, sports and local).`;

    const raw = await callLLM(userPrompt);
    const cards = parseCards(raw);
    if (!cards.length) throw new Error("Model returned no usable cards");

    // Save to the database so every device sees them. Ignore duplicates.
    const supabase = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    );
    const rows = cards.map((c) => ({
      ...c,
      category_slug: slug,
      source: "llm",
      person_id: hasPerson && person.id ? person.id : null,
    }));
    // De-dupe by hand: a hook is unique per deck for generic cards, but two
    // different people in the same deck may both get a "Warm re-open" card.
    const { data: existing } = await supabase
      .from("cards")
      .select("hook,person_id")
      .eq("category_slug", slug);
    const seen = new Set(
      (existing || []).map((r: { hook: string; person_id: string | null }) =>
        (r.person_id || "") + "|" + String(r.hook).toLowerCase()),
    );
    const toInsert = rows.filter((r) => !seen.has((r.person_id || "") + "|" + r.hook.toLowerCase()));

    let error = null;
    if (toInsert.length) {
      const res = await supabase.from("cards").insert(toInsert);
      error = res.error;
      if (error) console.error("insert failed:", error.message);
    }

    return new Response(JSON.stringify({ cards, saved: !error }), {
      headers: { ...CORS, "Content-Type": "application/json" },
    });
  } catch (e) {
    return new Response(JSON.stringify({ error: String(e?.message || e) }), {
      status: 500,
      headers: { ...CORS, "Content-Type": "application/json" },
    });
  }
});
