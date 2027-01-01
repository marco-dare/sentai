// Sentài · la mail di avviso scritta da noi: oggetto, testo semplice e pagina.
//
// Un titolo che dice quante schede, poi una riga per scheda con l'essenziale (numero, ora, nome, che cosa fa, dove vive, l'inizio
// della descrizione), un pulsante solo e i conti in fondo. Nella mail non ci sono «Approva» e «Rifiuta»: i servizi di posta aprono i link
// per controllarli, e deciderebbero loro. Si decide sulla pagina.
// Tutto quello che viene dalle schede lo ha scritto chiunque: qui diventa sempre testo, mai codice.
// Niente di Deno in questo file: si prova anche con node (node prova.ts).

export type Scheda = {
  n: number; nome: string; ruolo: string | null; citta: string | null; descrizione: string | null;
  edizioni: number[] | null; online: boolean; sospetta: boolean; creata: string;
};
export type Conti = { attesa: number; sospette: number; sito: number };
export type Mail = { oggetto: string; testo: string; html: string };
export type Cosa = {
  schede: Scheda[]; conti: Conti; promemoria: boolean;
  link: string;    // il magic link di chi la riceve
  sito: string;    // https://sentai.it
  prova?: boolean; // una prova mandata a mano: lo dice nell'oggetto e nella nota
  ora?: Date;
};

// i colori del tema chiaro del sito
const BG = '#F3EADB', INK = '#2B1A17', CHAIR = '#6C0E03', MUTE = '#675852', RULE = '#B7ACA0';
const F = "-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif";
const RIGHE = 10; // oltre, la mail dice quante altre

const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');

// una riga sola, senza caratteri di controllo. Una parola senza fine (un indirizzo, o lettere a caso) si accorcia: allargherebbe la mail
function pulito(v: unknown): string {
  return (typeof v === 'string' ? v : '').replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ').replace(/\s+/g, ' ').trim()
    .replace(/\S{41,}/g, (p) => p.slice(0, 40) + '…');
}

// taglia alla parola, con i puntini
function corto(s: string, max: number): string {
  if (s.length <= max) return s;
  const t = s.slice(0, max), i = t.lastIndexOf(' ');
  return (i > max * 0.6 ? t.slice(0, i) : t).replace(/[\s,;:.]+$/, '') + '…';
}

const conta = (n: number, una: string, tante: string) => (n === 1 ? una : tante.replace('%', String(n)));

// «oggi alle 18:42», «ieri alle 23:10», «il 28 dicembre alle 10:07», con l'ora italiana
function quando(creata: string, ora: Date): string {
  try {
    const d = new Date(creata);
    if (isNaN(d.getTime())) return '';
    const giorno = (x: Date) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Rome', year: 'numeric', month: '2-digit', day: '2-digit' }).format(x);
    const hm = new Intl.DateTimeFormat('it-IT', { timeZone: 'Europe/Rome', hour: '2-digit', minute: '2-digit', hour12: false }).format(d);
    const fa = Math.round((Date.parse(giorno(ora)) - Date.parse(giorno(d))) / 86_400_000);
    if (fa === 0) return `oggi alle ${hm}`;
    if (fa === 1) return `ieri alle ${hm}`;
    return `il ${new Intl.DateTimeFormat('it-IT', { timeZone: 'Europe/Rome', day: 'numeric', month: 'long' }).format(d)} alle ${hm}`;
  } catch {
    return '';
  }
}

type Riga = { capo: string; stato: string; nome: string; ruolo: string; citta: string; dove: string; desc: string; sospetta: boolean };

function riga(s: Scheda, ora: Date, lunga: boolean): Riga {
  const anni = Array.isArray(s.edizioni) ? s.edizioni.filter((a) => Number.isInteger(a)) : [];
  return {
    capo: [`n. ${Number(s.n)}`, quando(s.creata, ora)].filter(Boolean).join(' · '),
    stato: s.sospetta ? 'sospetta, nascosta' : s.online ? 'già sul sito' : '',
    nome: corto(pulito(s.nome), 90) || 'Senza nome',
    ruolo: corto(pulito(s.ruolo), 120),
    citta: corto(pulito(s.citta), 80),
    dove: [corto(pulito(s.citta), 80), anni.length ? `Sentài ${anni.join(', ')}` : ''].filter(Boolean).join(' · '),
    desc: corto(pulito(s.descrizione), lunga ? 420 : 150),
    sospetta: !!s.sospetta,
  };
}

const NOTA_SOSPETTA = 'Non è passata dai controlli del modulo. Se è una persona vera, approvala.';
const NOTA_LINK = 'Il link vale un’ora e una volta sola, e fa entrare come te: non inoltrare questa mail. Dopo, la pagina te ne manda uno nuovo.';
const NOTA_PROVA = 'Questa è una prova: le schede sono le ultime tre già sul sito.';

export function componi(c: Cosa): Mail {
  const ora = c.ora ?? new Date(), tutte = c.schede, n = tutte.length;
  const righe = tutte.slice(0, RIGHE).map((s) => riga(s, ora, n === 1)), altre = n - righe.length;
  const una = n === 1 ? righe[0] : null;

  const titolo = c.promemoria ? conta(n, 'Una scheda aspetta', '% schede aspettano') : conta(n, 'Una scheda nuova', '% schede nuove');
  const oggetto = (c.prova ? 'Prova · ' : '') + (c.promemoria
    ? conta(n, 'Promemoria: una scheda aspetta', 'Promemoria: % schede aspettano')
    : una ? `Scheda nuova: ${una.nome}` : `${n} schede nuove su Sentài`);

  // la riga grigia che la posta mostra accanto al titolo
  const nomi = righe.slice(0, 4).map((r) => r.nome), resto = n - nomi.length;
  const anteprima = una && !c.promemoria
    ? [[una.ruolo, una.citta].filter(Boolean).join(', '), una.sospetta ? 'Sospetta, nascosta' : una.stato ? 'È già sul sito' : 'Aspetta il tuo sì'].filter(Boolean).join('. ') + '.'
    : nomi.join(', ') + (resto > 0 ? ` e ${conta(resto, 'un’altra', 'altre %')}` : '') + '.';

  const conti = `In attesa ${Number(c.conti.attesa) || 0} · Sospette ${Number(c.conti.sospette) || 0} · Sul sito ${Number(c.conti.sito) || 0}`;
  const dominio = c.sito.replace(/^https?:\/\//, '');

  // ── il testo semplice ──
  const testo = [
    titolo, '',
    ...righe.flatMap((r) => [...[r.capo + (r.stato ? ` · ${r.stato}` : ''), r.nome, r.ruolo, r.dove, r.desc, r.sospetta ? NOTA_SOSPETTA : ''].filter(Boolean), '']),
    ...(altre > 0 ? [`E ${conta(altre, 'un’altra', 'altre %')}.`, ''] : []),
    'Leggi e decidi:', c.link, '',
    ...(c.prova ? [NOTA_PROVA] : []), NOTA_LINK, '',
    conti, `Ricevi questa mail perché curi l’archivio di Sentài. ${dominio}`,
  ].join('\n');

  // ── la pagina ──
  const p = (stile: string, t: string) => (t ? `<div style="${stile}">${t}</div>` : '');
  const piccolo = `font-size:14px;line-height:19px;color:${MUTE}`;
  const blocchi = righe.map((r) => `<tr><td style="border-top:1px solid ${RULE};padding:16px 0 18px">` +
    p(piccolo, esc(r.capo) + (r.stato ? ` · ${r.sospetta ? `<span style="color:${CHAIR}">${esc(r.stato)}</span>` : esc(r.stato)}` : '')) +
    p(`font-size:20px;line-height:24px;font-weight:500;letter-spacing:-.01em;color:${INK};margin:6px 0 4px`, esc(r.nome)) +
    p(`font-size:14px;line-height:19px;color:${INK}`, esc(r.ruolo)) +
    p(piccolo, esc(r.dove)) +
    p(`font-size:14px;line-height:20px;color:${INK};margin-top:8px`, esc(r.desc)) +
    (r.sospetta ? p(`${piccolo};margin-top:8px`, esc(NOTA_SOSPETTA)) : '') +
    '</td></tr>').join('\n');

  const html = `<!DOCTYPE html>
<html lang="it">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light only">
<meta name="supported-color-schemes" content="light only">
<title>${esc(oggetto)}</title>
</head>
<body style="margin:0;padding:0;background:${BG};-webkit-text-size-adjust:100%">
<div style="display:none;max-height:0;overflow:hidden;opacity:0;font-size:1px;line-height:1px;color:${BG}">${esc(anteprima)}</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="${BG}" style="background:${BG}">
<tr><td align="center" style="padding:36px 20px 30px">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="max-width:576px;table-layout:fixed;font-family:${F};color:${INK};text-align:left;word-break:break-word;overflow-wrap:anywhere">
<tr><td style="padding:0 0 38px"><img src="${esc(c.sito)}/assets/sentai-mail.png" width="88" height="46" alt="Sentài" style="display:block;border:0;outline:none;font-family:${F};font-size:20px;font-weight:500;color:${INK}"></td></tr>
<tr><td style="padding:0 0 22px;font-size:28px;line-height:31px;font-weight:500;letter-spacing:-.01em;color:${INK}">${esc(titolo)}</td></tr>
${blocchi}
${altre > 0 ? `<tr><td style="border-top:1px solid ${RULE};padding:16px 0 18px;${piccolo}">${esc(`E ${conta(altre, 'un’altra', 'altre %')}.`)}</td></tr>` : ''}
<tr><td style="padding:10px 0 0">
<table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td bgcolor="${INK}" style="background:${INK}"><a href="${esc(c.link)}" style="display:inline-block;padding:15px 22px;font-family:${F};font-size:16px;line-height:19px;font-weight:500;color:${BG};text-decoration:none">Leggi e decidi</a></td></tr></table>
</td></tr>
<tr><td style="padding:12px 0 0;${piccolo}">${c.prova ? esc(NOTA_PROVA) + '<br>' : ''}${esc(NOTA_LINK)}</td></tr>
<tr><td style="padding:36px 0 0"><div style="border-top:1px solid ${RULE};padding-top:16px;${piccolo}">${esc(conti)}<br>Ricevi questa mail perché curi l’archivio di Sentài. <a href="${esc(c.sito)}" style="color:${MUTE}">${esc(dominio)}</a></div></td></tr>
</table>
</td></tr>
</table>
</body>
</html>
`;
  return { oggetto, testo, html };
}
