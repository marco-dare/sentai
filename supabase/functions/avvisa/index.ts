// Sentài · l'avviso di una scheda nuova
//
// La sveglia il database, ogni due minuti, solo se c'è una scheda di cui non ha ancora avvisato (supabase/approvazione.sql). Fa mandare
// a Supabase un magic link a chi cura l'archivio, cioè alle persone della tabella amministratori (supabase/statistiche.sql). Il link apre
// la pagina di revisione (revisione.html) con l'accesso già fatto: lì le schede si leggono e si approvano o si rifiutano.
// La mail la scrive e la spedisce Supabase, con il suo testo: delle schede non dice niente. Quando arriva vuol dire che c'è da leggere.
// Qui non c'è nessun servizio di posta e nessuna chiave da configurare.
//
// Da pubblicare con il nome «avvisa», senza verifica del JWT: entra solo chi ha il codice che il database tiene in Vault, lo stesso di «siti».
// SITO (l'indirizzo del sito) è facoltativo. L'indirizzo della pagina deve stare tra i Redirect URLs del progetto, altrimenti il link porta alla home.
// La posta di Supabase ne manda poche all'ora: se una non parte non si segna niente, e si riprova al prossimo turno.

const SITO = (Deno.env.get('SITO') ?? 'https://sentai.it').replace(/\/+$/, '');
const EMRX = /^[^\s@<>"]+@[^\s@<>"]+\.[a-z]{2,}$/i;

type Lavoro = { nuove: number[]; attesa: number; online: number; sospette: number };

// un motivo per fermarsi, con lo stato e un codice breve. Il dettaglio resta nei registri
class Stop extends Error {
  constructor(public status: number, public code: string, public detail = '') {
    super(code);
  }
}

// ── il database ──────────────────────────────────────────────────────────────
function chiave(): string {
  try {
    const k = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') ?? '{}').default;
    if (typeof k === 'string' && k) return k;
  } catch { /* si prova con quella singola */ }
  return Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
}

function testate(): Record<string, string> {
  const key = chiave(), headers: Record<string, string> = { apikey: key, 'Content-Type': 'application/json' };
  if (key.startsWith('eyJ')) headers.Authorization = `Bearer ${key}`;
  return headers;
}

async function rpc(nome: string, body: unknown = {}): Promise<unknown> {
  const r = await fetch(`${Deno.env.get('SUPABASE_URL')}/rest/v1/rpc/${nome}`, { method: 'POST', headers: testate(), body: JSON.stringify(body), signal: AbortSignal.timeout(10_000) });
  if (!r.ok) throw new Stop(502, 'database', `${nome} ${r.status}`);
  const t = await r.text();
  return t ? JSON.parse(t) : null;
}

// ── il magic link ────────────────────────────────────────────────────────────
// Lo stesso accesso per email che Supabase dà a chiunque abbia un utente: qui lo si chiede per chi amministra, e solo per chi c'è già
// (create_user false: un indirizzo che non è tra gli utenti non riceve niente e non diventa un utente).
async function spedisci(a: string): Promise<void> {
  const r = await fetch(`${Deno.env.get('SUPABASE_URL')}/auth/v1/otp?redirect_to=${encodeURIComponent(`${SITO}/revisione.html`)}`, {
    method: 'POST',
    headers: testate(),
    body: JSON.stringify({ email: a, create_user: false }),
    signal: AbortSignal.timeout(15_000),
  });
  if (r.ok) return;
  let nome = '';
  try { nome = String((await r.json())?.error_code ?? ''); } catch { /* risposta senza dettagli */ }
  throw new Stop(r.status === 429 ? 429 : 502, 'posta', `${r.status} ${nome}`); // nei registri lo stato e il nome dell'errore, mai l'indirizzo
}

Deno.serve(async (req: Request) => {
  const dico = (status: number, body: unknown) =>
    new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' } });
  try {
    const codice = req.headers.get('x-codice') ?? '';
    if (req.method !== 'POST' || !/^[0-9a-f]{64}$/.test(codice) || await rpc('siti_codice', { codice }) !== true) return dico(403, { error: 'no' });
    const dest = ((await rpc('avvisi_destinatari')) as string[] | null ?? []).filter((a) => typeof a === 'string' && EMRX.test(a));
    if (!dest.length) {
      await rpc('avvisi_rimanda').catch(() => {}); // si riprova tra dieci minuti, non ogni due
      throw new Stop(503, 'posta', 'nessun amministratore a cui scrivere');
    }
    let promemoria = false;
    try { promemoria = (await req.json())?.promemoria === true; } catch { /* corpo vuoto: avviso normale */ }

    const l = await rpc('avvisi_prendi', { promemoria }) as Lavoro | null; // prende il turno: una mail ogni dieci minuti al massimo
    if (!l || !Array.isArray(l.nuove) || !l.nuove.length) return dico(200, { mandata: false });

    // a ognuno il suo link. Basta che ne parta uno perché le schede risultino avvisate: chi non l'ha ricevuto entra con email e password
    let partite = 0, ultimo: unknown = null;
    for (const a of dest) {
      try { await spedisci(a); partite++; } catch (e) { ultimo = e; }
    }
    if (!partite) throw ultimo; // se non parte non si segna niente: si riprova al prossimo turno
    await rpc('avvisi_fatto', { nuove: l.nuove });
    console.log(`ok · ${promemoria ? 'promemoria' : 'avviso'} · mail ${partite} di ${dest.length} · nuove ${l.nuove.length} · attesa ${l.attesa} · online ${l.online} · sospette ${l.sospette}`); // nei registri solo i conti
    return dico(200, { mandata: true });
  } catch (e) {
    const s = e instanceof Stop ? e : new Stop(502, 'errore', e instanceof Error ? e.name : '');
    console.error(`${s.status} ${s.code} ${s.detail}`);
    return dico(s.status, { error: s.code });
  }
});
