// Sentài · spedire una mail da una casella nostra, parlando SMTP con il suo server.
//
// Fa solo quello che serve all'avviso: collegamento già cifrato (porta 465: la 25 e la 587 da una funzione di Supabase non escono),
// accesso con utente e password della casella, un destinatario, un messaggio con testo semplice e pagina.
// Nessuna libreria. Chi apre il collegamento lo decide chi chiama, così si prova anche con node.
// Negli errori non finiscono mai indirizzi, password o le risposte del server: solo il passo e il numero.

export type Canale = { read(p: Uint8Array): Promise<number | null>; write(p: Uint8Array): Promise<number>; close(): void };
export type Casella = { host: string; porta: number; utente: string; password: string; da: string };
export type Busta = { oggetto: string; testo: string; html: string };

const enc = new TextEncoder();

function b64(s: string): string {
  const b = enc.encode(s);
  let bin = '';
  for (let i = 0; i < b.length; i++) bin += String.fromCharCode(b[i]);
  return btoa(bin);
}

// il corpo in base64, a righe di 76: niente righe troppo lunghe e nessun punto a inizio riga
const corpo = (s: string) => (b64(s).match(/.{1,76}/g) ?? []).join('\r\n');

// un'intestazione con lettere accentate: parole codificate di 75 caratteri al massimo, tagliate tra una lettera e l'altra
function parola(s: string): string {
  const pulita = s.replace(/[\u0000-\u001f\u007f]+/g, ' ').trim();
  if (/^[\x20-\x7e]*$/.test(pulita) && !/=\?/.test(pulita)) return pulita;
  const pezzi: string[] = [];
  let pezzo = '';
  for (const ch of pulita) {
    if (enc.encode(pezzo + ch).length > 45) { pezzi.push(pezzo); pezzo = ''; }
    pezzo += ch;
  }
  if (pezzo) pezzi.push(pezzo);
  return pezzi.map((x) => `=?UTF-8?B?${b64(x)}?=`).join('\r\n ');
}

const dominio = (a: string) => a.slice(a.lastIndexOf('@') + 1).toLowerCase();

// il messaggio intero, intestazioni e due versioni del testo
export function messaggio(da: string, nome: string, a: string, m: Busta, ora = new Date()): string {
  const bordo = `sentai-${crypto.randomUUID()}`;
  return [
    `From: ${parola(nome)} <${da}>`,
    `To: <${a}>`,
    `Subject: ${parola(m.oggetto)}`,
    `Date: ${ora.toUTCString().replace('GMT', '+0000')}`,
    `Message-ID: <${crypto.randomUUID()}@${dominio(da)}>`,
    'MIME-Version: 1.0',
    'Auto-Submitted: auto-generated',
    'Content-Type: multipart/alternative;',
    ` boundary="${bordo}"`,
    '',
    `--${bordo}`,
    'Content-Type: text/plain; charset=utf-8',
    'Content-Transfer-Encoding: base64',
    '',
    corpo(m.testo),
    `--${bordo}`,
    'Content-Type: text/html; charset=utf-8',
    'Content-Transfer-Encoding: base64',
    '',
    corpo(m.html),
    `--${bordo}--`,
    '',
  ].join('\r\n');
}

// spedisce un messaggio a un indirizzo. Se qualcosa non va lancia un errore con il passo e il numero della risposta
export async function manda(apri: (host: string, porta: number) => Promise<Canale>, c: Casella, a: string, msg: string, attesa = 15_000): Promise<void> {
  let canale: Canale | null = null, scaduto = false, passo = 'collegamento';
  let scade: (e: Error) => void = () => {};
  const fuori = new Promise<never>((_, no) => { scade = no; });
  fuori.catch(() => {});
  // allo scadere si chiude il collegamento: la lettura in corso si interrompe lì
  const sveglia = setTimeout(() => { scaduto = true; try { canale?.close(); } catch { /* già chiuso */ } scade(new Error('tempo')); }, attesa);
  const dec = new TextDecoder(), tmp = new Uint8Array(4096);
  let buf = '';

  // una risposta intera: l'ultima riga ha il numero seguito da uno spazio, quelle prima da un trattino
  const risposta = async (): Promise<{ n: number; t: string }> => {
    for (;;) {
      const i = buf.lastIndexOf('\n');
      if (i >= 0) {
        const righe = buf.slice(0, i).split('\n'), ultima = righe[righe.length - 1];
        if (/^\d{3}(?: |\r?$)/.test(ultima)) { const t = buf.slice(0, i + 1); buf = buf.slice(i + 1); return { n: Number(ultima.slice(0, 3)), t }; }
      }
      if (buf.length > 65_536) throw new Error('troppo');
      const letti = await canale!.read(tmp);
      if (letti === null) throw new Error('chiuso');
      buf += dec.decode(tmp.subarray(0, letti), { stream: true });
    }
  };
  const scrivi = async (s: string) => {
    const b = enc.encode(s);
    for (let o = 0; o < b.length;) o += await canale!.write(b.subarray(o));
  };
  const dico = async (riga: string, nome: string, ...buoni: number[]): Promise<string> => {
    passo = nome;
    await scrivi(riga + '\r\n');
    const r = await risposta();
    if (!buoni.includes(r.n)) throw new Error(String(r.n));
    return r.t;
  };

  try {
    canale = await Promise.race([
      apri(c.host, c.porta).then((x) => { if (scaduto) { try { x.close(); } catch { /* già chiuso */ } } return x; }),
      fuori,
    ]);
    passo = 'saluto';
    const s = await risposta();
    if (s.n !== 220) throw new Error(String(s.n));
    const modi = (/^250[ -]AUTH[ =]([^\r\n]*)/im.exec(await dico(`EHLO ${dominio(c.da)}`, 'ehlo', 250))?.[1] ?? '').toUpperCase().split(/\s+/);
    if (modi.includes('PLAIN') || !modi.includes('LOGIN')) {
      await dico(`AUTH PLAIN ${b64(`\u0000${c.utente}\u0000${c.password}`)}`, 'accesso', 235);
    } else {
      await dico('AUTH LOGIN', 'accesso', 334);
      await dico(b64(c.utente), 'accesso', 334);
      await dico(b64(c.password), 'accesso', 235);
    }
    await dico(`MAIL FROM:<${c.da}>`, 'mittente', 250);
    await dico(`RCPT TO:<${a}>`, 'destinatario', 250, 251);
    await dico('DATA', 'dati', 354);
    await dico(msg.replace(/\r?\n/g, '\r\n').replace(/^\./gm, '..').replace(/\r\n$/, '') + '\r\n.', 'consegna', 250);
    await scrivi('QUIT\r\n').catch(() => {});
  } catch (e) {
    throw new Error(`smtp ${passo} ${scaduto ? 'tempo' : e instanceof Error ? e.message.slice(0, 12) : ''}`.trim());
  } finally {
    clearTimeout(sveglia);
    try { canale?.close(); } catch { /* già chiuso */ }
  }
}
