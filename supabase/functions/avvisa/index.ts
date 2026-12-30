// Sentài · la mail che avvisa di una scheda nuova
//
// La sveglia il database, ogni due minuti, solo se c'è una scheda di cui non ha ancora avvisato (supabase/approvazione.sql). Manda una mail
// a chi cura l'archivio, con un link alla pagina di revisione (revisione.html), dove le schede si leggono e si approvano o si rifiutano.
// Nella mail non c'è niente delle schede: solo quante sono e il link. Così il servizio di posta non riceve dati delle persone.
// Il link porta una chiave scelta qui a caso. Nel database resta solo la sua impronta, per sette giorni.
//
// Da pubblicare con il nome «avvisa», senza verifica del JWT: entra solo chi ha il codice che il database tiene in Vault, lo stesso di «siti».
// La posta parte con Resend. In Edge Functions → Secrets servono RESEND_API_KEY e AVVISI_A (l'indirizzo che riceve); AVVISI_DA (il mittente)
// e SITO (l'indirizzo del sito) sono facoltativi. Finché mancano i primi due risponde 503 e riprova dopo dieci minuti.

const SITO = (Deno.env.get('SITO') ?? 'https://sentai.it').replace(/\/+$/, '');
const DA = Deno.env.get('AVVISI_DA') ?? 'Sentài <onboarding@resend.dev>';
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

async function rpc(nome: string, body: unknown = {}): Promise<unknown> {
  const key = chiave(), headers: Record<string, string> = { apikey: key, 'Content-Type': 'application/json' };
  if (key.startsWith('eyJ')) headers.Authorization = `Bearer ${key}`;
  const r = await fetch(`${Deno.env.get('SUPABASE_URL')}/rest/v1/rpc/${nome}`, { method: 'POST', headers, body: JSON.stringify(body), signal: AbortSignal.timeout(10_000) });
  if (!r.ok) throw new Stop(502, 'database', `${nome} ${r.status}`);
  const t = await r.text();
  return t ? JSON.parse(t) : null;
}

// ── la mail ──────────────────────────────────────────────────────────────────
const conta = (n: number, una: string, tante: string) => (n === 1 ? una : tante.replace('%', String(n)));

// Solo conti: niente nomi e niente testi delle schede
function scrivi(l: Lavoro, promemoria: boolean): { oggetto: string; righe: string[] } {
  const leggere = l.attesa + l.online + l.sospette, righe: string[] = [];
  if (promemoria) righe.push(conta(leggere, 'C’è ancora una scheda da leggere.', 'Ci sono ancora % schede da leggere.'));
  else righe.push(conta(l.nuove.length, 'È arrivata una scheda nuova.', 'Sono arrivate % schede nuove.'));
  if (l.attesa) righe.push(conta(l.attesa, 'Una aspetta la tua approvazione: finché non la approvi sul sito non si vede.', '% aspettano la tua approvazione: finché non le approvi sul sito non si vedono.'));
  if (l.online) righe.push(conta(l.online, 'Una è già sul sito: se non va bene la puoi nascondere.', '% sono già sul sito: se non vanno bene le puoi nascondere.'));
  if (l.sospette) righe.push(conta(l.sospette, 'Una sembra mandata da un programma: è nascosta.', '% sembrano mandate da un programma: sono nascoste.'));
  return { oggetto: conta(leggere, 'Sentài · una scheda da leggere', 'Sentài · % schede da leggere'), righe };
}

const esc = (t: string) => t.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

async function spedisci(posta: string, a: string, l: Lavoro, link: string, promemoria: boolean): Promise<void> {
  const { oggetto, righe } = scrivi(l, promemoria);
  const coda = 'Il link vale sette giorni e apre le schede da leggere: non inoltrare questa mail.';
  const text = `${righe.join('\n')}\n\nLeggi e decidi:\n${link}\n\n${coda}\n`;
  const html = `<div style="font:16px/1.45 system-ui,-apple-system,'Segoe UI',sans-serif;color:#35231F;max-width:30em">`
    + righe.map((r) => `<p style="margin:0 0 10px">${esc(r)}</p>`).join('')
    + `<p style="margin:26px 0"><a href="${esc(link)}" style="display:inline-block;padding:14px 20px;background:#35231F;color:#ffffff;text-decoration:none;font-weight:500">Leggi e decidi</a></p>`
    + `<p style="margin:0;font-size:13px;color:#7a6a66">${esc(coda)}</p></div>`;
  const r = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: { Authorization: `Bearer ${posta}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ from: DA, to: [a], subject: oggetto, text, html }),
    signal: AbortSignal.timeout(15_000),
  });
  if (r.ok) return;
  let nome = '';
  try { nome = String((await r.json())?.name ?? ''); } catch { /* risposta senza dettagli */ }
  throw new Stop(502, 'posta', `${r.status} ${nome}`); // nei registri lo stato e il nome dell'errore, mai l'indirizzo
}

// ── la chiave del link ───────────────────────────────────────────────────────
const b64url = (b: Uint8Array) => btoa(String.fromCharCode(...b)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, '0')).join('');

Deno.serve(async (req: Request) => {
  const dico = (status: number, body: unknown) =>
    new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' } });
  try {
    const codice = req.headers.get('x-codice') ?? '';
    if (req.method !== 'POST' || !/^[0-9a-f]{64}$/.test(codice) || await rpc('siti_codice', { codice }) !== true) return dico(403, { error: 'no' });
    const posta = Deno.env.get('RESEND_API_KEY') ?? '', a = (Deno.env.get('AVVISI_A') ?? '').trim();
    if (!posta || !EMRX.test(a)) {
      await rpc('avvisi_rimanda').catch(() => {}); // si riprova tra dieci minuti, non ogni due
      throw new Stop(503, 'posta', 'mancano RESEND_API_KEY o AVVISI_A');
    }
    let promemoria = false;
    try { promemoria = (await req.json())?.promemoria === true; } catch { /* corpo vuoto: avviso normale */ }

    const l = await rpc('avvisi_prendi', { promemoria }) as Lavoro | null; // prende il turno: una mail ogni dieci minuti al massimo
    if (!l || !Array.isArray(l.nuove) || !l.nuove.length) return dico(200, { mandata: false });

    const segreto = b64url(crypto.getRandomValues(new Uint8Array(32)));
    await rpc('avvisi_chiave', { impronta: hex(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(segreto))) });
    await spedisci(posta, a, l, `${SITO}/revisione.html#${segreto}`, promemoria); // se non parte non si segna niente: si riprova al prossimo turno
    await rpc('avvisi_fatto', { nuove: l.nuove });
    console.log(`ok · ${promemoria ? 'promemoria' : 'avviso'} · nuove ${l.nuove.length} · attesa ${l.attesa} · online ${l.online} · sospette ${l.sospette}`); // nei registri solo i conti
    return dico(200, { mandata: true });
  } catch (e) {
    const s = e instanceof Stop ? e : new Stop(502, 'errore', e instanceof Error ? e.name : '');
    console.error(`${s.status} ${s.code} ${s.detail}`);
    return dico(s.status, { error: s.code });
  }
});
