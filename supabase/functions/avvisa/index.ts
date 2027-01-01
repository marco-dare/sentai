// Sentài · l'avviso di una scheda nuova
//
// La sveglia il database, ogni due minuti, solo se c'è una scheda di cui non ha ancora avvisato (supabase/approvazione.sql). Fa mandare
// a Supabase un magic link a chi cura l'archivio, cioè alle persone della tabella amministratori (supabase/statistiche.sql). Il link apre
// la pagina di revisione (revisione.html) con l'accesso già fatto: lì le schede si leggono e si approvano o si rifiutano.
//
// La mail può partire in due modi.
//   · Scritta da noi, se tra i segreti della funzione c'è una casella da cui spedire (POSTA_UTENTE e POSTA_PASSWORD): dice quante schede
//     sono arrivate e l'essenziale di ognuna, con un pulsante che porta il magic link. La compone mail.ts, la spedisce smtp.ts.
//     Il link lo dà Supabase senza mandare niente (admin/generate_link): vale come quello di prima, un'ora e una volta sola.
//   · Scritta da Supabase, con il suo testo in inglese, se la casella non c'è o se la nostra mail non parte: è il ripiego, ed è com'era prima.
//     Delle schede non dice niente. Quando arriva vuol dire che c'è da leggere.
//
// I segreti della casella (Edge Functions → Secrets):
//   POSTA_UTENTE    l'indirizzo della casella, che è anche il mittente
//   POSTA_PASSWORD  la sua password
//   POSTA_HOST      facoltativo: il server per spedire. Se manca, smtp.mail.ovh.net (la casella del dominio su OVH)
//   POSTA_PORTA     facoltativo: 465, cioè collegamento già cifrato. La 25 e la 587 da qui non escono
//   POSTA_DA        facoltativo: un mittente diverso dall'utente
// Per tornare alla mail di Supabase basta togliere POSTA_PASSWORD.
//
// Da pubblicare con il nome «avvisa», senza verifica del JWT: entra solo chi ha il codice che il database tiene in Vault, lo stesso di «siti».
// SITO (l'indirizzo del sito) è facoltativo. L'indirizzo della pagina deve stare tra i Redirect URLs del progetto, altrimenti il link porta alla home.
// La posta di Supabase ne manda poche all'ora: se una non parte non si segna niente, e si riprova al prossimo turno.

import { componi, type Scheda } from './mail.ts';
import { manda, messaggio, type Casella } from './smtp.ts';

const SITO = (Deno.env.get('SITO') ?? 'https://sentai.it').replace(/\/+$/, '');
const EMRX = /^[^\s@<>"]+@[^\s@<>"]+\.[a-z]{2,}$/i;

type Lavoro = { nuove: number[]; attesa: number; online: number; sospette: number };
type Dettagli = { schede: Scheda[]; sito: number };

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

// ── la mail scritta da noi ───────────────────────────────────────────────────
// la casella da cui spedire, se c'è
function casella(): Casella | null {
  const utente = (Deno.env.get('POSTA_UTENTE') ?? '').trim(), password = Deno.env.get('POSTA_PASSWORD') ?? '';
  const da = (Deno.env.get('POSTA_DA') ?? '').trim() || utente;
  const host = (Deno.env.get('POSTA_HOST') ?? '').trim() || 'smtp.mail.ovh.net', porta = Number(Deno.env.get('POSTA_PORTA') ?? '') || 465;
  if (!utente || !password || !EMRX.test(da) || /[\s<>]/.test(utente) || !/^[a-z0-9.-]+$/i.test(host)) return null;
  return { host, porta, utente, password, da };
}

// il magic link, senza che Supabase mandi niente. Solo per chi è già tra gli utenti: i destinatari vengono da lì
async function collegamento(a: string): Promise<string> {
  const qui = `${SITO}/revisione.html`;
  const r = await fetch(`${Deno.env.get('SUPABASE_URL')}/auth/v1/admin/generate_link?redirect_to=${encodeURIComponent(qui)}`, {
    method: 'POST',
    headers: testate(),
    body: JSON.stringify({ type: 'magiclink', email: a, redirect_to: qui }),
    signal: AbortSignal.timeout(15_000),
  });
  if (!r.ok) throw new Stop(502, 'link', String(r.status));
  const link = String((await r.json())?.action_link ?? '');
  // deve essere un link di accesso di questo progetto che torna alla pagina di revisione, altrimenti non si spedisce
  let u: URL;
  try { u = new URL(link); } catch { throw new Stop(502, 'link', 'forma'); }
  if (u.origin !== new URL(Deno.env.get('SUPABASE_URL') ?? '').origin || !u.pathname.endsWith('/auth/v1/verify') || !u.searchParams.get('token')
      || u.searchParams.get('redirect_to') !== qui) throw new Stop(502, 'link', 'forma');
  return link;
}

const apri = (hostname: string, port: number) => Deno.connectTls({ hostname, port });

async function scrivi(c: Casella, a: string, d: Dettagli, l: Lavoro, promemoria: boolean, prova = false): Promise<void> {
  const m = componi({ schede: d.schede, conti: { attesa: l.attesa, sospette: l.sospette, sito: d.sito }, promemoria, link: await collegamento(a), sito: SITO, prova });
  await manda(apri, c, a, messaggio(c.da, 'Sentài', a, m));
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
    let promemoria = false, prova = '';
    try { const b = await req.json(); promemoria = b?.promemoria === true; prova = typeof b?.prova === 'string' ? b.prova : ''; } catch { /* corpo vuoto: avviso normale */ }
    const posta = casella();

    // una prova, chiesta a mano dal database (avvisi_prova): le ultime tre schede già sul sito. Non prende il turno e non segna niente
    if (prova) {
      const d = await rpc('avvisi_schede', { nuove: [], prova: true }) as Dettagli | null;
      if (!d?.schede?.length) return dico(200, { prova, mandata: false, perche: 'nessuna scheda' });
      const l: Lavoro = { nuove: d.schede.map((s) => s.n), attesa: 0, online: 0, sospette: 0 };
      if (prova !== 'manda') { // solo com'è: niente link veri e niente spedizioni
        const m = componi({ schede: d.schede, conti: { attesa: 0, sospette: 0, sito: d.sito }, promemoria, link: `${SITO}/revisione.html`, sito: SITO, prova: true });
        return dico(200, { prova, casella: !!posta, oggetto: m.oggetto, testo: m.testo, html: m.html });
      }
      if (!posta) return dico(200, { prova, mandata: false, perche: 'casella non collegata' });
      let andate = 0, errore = '';
      for (const a of dest) {
        try { await scrivi(posta, a, d, l, promemoria, true); andate++; } catch (e) { errore = e instanceof Stop ? `${e.code} ${e.detail}` : e instanceof Error ? e.message : 'errore'; }
      }
      console.log(`prova · mail ${andate} di ${dest.length}${errore ? ` · ${errore}` : ''}`);
      return dico(200, { prova, mandata: andate > 0, mail: andate, di: dest.length, errore });
    }

    const l = await rpc('avvisi_prendi', { promemoria }) as Lavoro | null; // prende il turno: una mail ogni dieci minuti al massimo
    if (!l || !Array.isArray(l.nuove) || !l.nuove.length) return dico(200, { mandata: false });

    // con la casella: i dettagli delle schede, per scrivere la mail noi. Se non si leggono si ripiega sulla mail di Supabase
    let d: Dettagli | null = null;
    if (posta) {
      try { d = await rpc('avvisi_schede', { nuove: l.nuove }) as Dettagli | null; } catch (e) { console.error(`dettagli ${e instanceof Stop ? e.detail : ''}`); }
      if (!d?.schede?.length) d = null;
    }

    // a ognuno il suo link. Basta che ne parta uno perché le schede risultino avvisate: chi non l'ha ricevuto entra con email e password
    let partite = 0, nostre = 0, ultimo: unknown = null;
    for (const a of dest) {
      if (posta && d) {
        try { await scrivi(posta, a, d, l, promemoria); partite++; nostre++; continue; } catch (e) {
          console.error(`ripiego · ${e instanceof Stop ? `${e.code} ${e.detail}` : e instanceof Error ? e.message : 'errore'}`); // poi si prova con la mail di Supabase
        }
      }
      try { await spedisci(a); partite++; } catch (e) { ultimo = e; }
    }
    if (!partite) throw ultimo; // se non parte non si segna niente: si riprova al prossimo turno
    await rpc('avvisi_fatto', { nuove: l.nuove });
    console.log(`ok · ${promemoria ? 'promemoria' : 'avviso'} · mail ${partite} di ${dest.length} · nostre ${nostre} · nuove ${l.nuove.length} · attesa ${l.attesa} · online ${l.online} · sospette ${l.sospette}`); // nei registri solo i conti
    return dico(200, { mandata: true });
  } catch (e) {
    const s = e instanceof Stop ? e : new Stop(502, 'errore', e instanceof Error ? e.name : '');
    console.error(`${s.status} ${s.code} ${s.detail}`);
    return dico(s.status, { error: s.code });
  }
});
