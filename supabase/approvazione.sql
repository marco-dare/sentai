-- Sentài · le schede nuove: i controlli contro i programmi, l'avviso per email e l'approvazione
-- Da eseguire una volta nel progetto Supabase, dopo affinita.sql e statistiche.sql, e prima di pubblicare la funzione «avvisa» e la pagina nuova. Si può rilanciare.
--
-- Come funziona
--   1. Il modulo chiama aggiungi_scheda_protetta. Con la scheda manda due cose in più: un campo che una persona non vede e non riempie, e i secondi
--      passati tra l'apertura del modulo e l'invio. Un programma che compila tutto, o che manda in un attimo, si riconosce da lì.
--   2. Una scheda così non si butta, perché il controllo può sbagliare: resta nascosta e segnata (colonna sospetta), e la decidi tu.
--      Lo stesso vale per tutto quello che arriva senza passare da quei controlli: le funzioni di prima, o una riga scritta a mano.
--   3. Ogni due minuti il database guarda se c'è una scheda di cui non ti ha ancora avvisato, e sveglia la funzione «avvisa» (supabase/functions/avvisa),
--      che manda un magic link a chi cura l'archivio: le persone della tabella amministratori (statistiche.sql).
--      Se la funzione ha una casella da cui spedire, la mail la scriviamo noi: dice quante schede e l'essenziale di ognuna (vedi in fondo,
--      «la mail scritta da noi»). Se non ce l'ha, o se quella non parte, la mail è quella di Supabase, con il suo testo: delle schede non dice niente.
--   4. Il link apre revisione.html con l'accesso già fatto. La pagina mostra le schede da leggere così come si vedranno, con due pulsanti:
--      Approva e Rifiuta. Il link vale un'ora e una volta sola: dopo, la stessa pagina ne manda uno nuovo all'email che le si scrive.
--      Legge e decide solo chi sta tra gli amministratori. Un link inoltrato fa entrare come te: non va inoltrato.
--   5. Una scheda rifiutata resta nascosta e si cancella da sola dopo trenta giorni, come promette l'informativa.
--
-- Se le schede escono subito o aspettano la tua approvazione lo decide sempre l'interruttore di iscrizione-diretta.sql (impostazioni.subito_visibili).
-- L'avviso parte in tutti e due i casi: con l'interruttore acceso la scheda è già sul sito, e dalla pagina la puoi nascondere.

-- ── le colonne nuove ─────────────────────────────────────────────────────────
-- letta       quando l'hai letta e decisa, dalla pagina. Vuota: è ancora da leggere
-- rifiutata   quando l'hai rifiutata o nascosta. Dopo trenta giorni si cancella da sola
-- avvisata    quando è partita la mail che ne parla
-- sospetta    non è passata dai controlli del modulo: resta nascosta finché non la approvi
-- Da fuori nessuna delle quattro si legge: i permessi di persone sono colonna per colonna.
-- Le schede che ci sono già nascono lette e avvisate (il valore lo prendono dalla colonna, senza toccare le righe), e non sospette.
-- sospetta nasce false finché online c'è la pagina di prima. Quando c'è quella nuova si fa nascere true (vedi in fondo, «quando la pagina nuova è online»):
-- da lì la spegne solo aggiungi_scheda_protetta, e tutto quello che arriva per un'altra strada resta nascosto.
do $$
begin
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'persone' and column_name = 'letta') then
    alter table public.persone add column letta timestamptz default now();
    alter table public.persone alter column letta drop default;
  end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'persone' and column_name = 'avvisata') then
    alter table public.persone add column avvisata timestamptz default now();
    alter table public.persone alter column avvisata drop default;
  end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'persone' and column_name = 'sospetta') then
    alter table public.persone add column sospetta boolean not null default false;
  end if;
end;
$$;
alter table public.persone add column if not exists rifiutata timestamptz;
comment on column public.persone.letta is 'Quando chi cura l''archivio l''ha letta e decisa. Vuota: da leggere';
comment on column public.persone.rifiutata is 'Quando è stata rifiutata o nascosta dalla pagina di revisione. Dopo trenta giorni si cancella da sola';
comment on column public.persone.avvisata is 'Quando è partita la mail che avvisa di questa scheda';
comment on column public.persone.sospetta is 'Non è passata dai controlli del modulo: resta nascosta finché non la approvi';

-- una scheda sospetta non esce mai da sola, nemmeno con subito_visibili acceso
create or replace function public.persone_sospetta()
returns trigger language plpgsql set search_path = ''
as $$
begin
  if new.sospetta then new.approvata := false; end if;
  return new;
end;
$$;
revoke all on function public.persone_sospetta() from public, anon, authenticated;
drop trigger if exists persone_sospetta on public.persone;
create trigger persone_sospetta before insert on public.persone
  for each row execute function public.persone_sospetta();

-- ── aggiungere una scheda, con i controlli ───────────────────────────────────
-- La funzione che chiama la pagina di oggi: come aggiungi_scheda_affinita (affinita.sql), con gli stessi freni, più due cose mandate dal modulo.
--   miele     il campo nascosto. Una persona non lo vede: se arriva scritto, l'ha riempito un programma
--   secondi   quanto è passato tra l'apertura del modulo e l'invio. Meno di otto, o non detto: non l'ha compilato una persona
-- È sospetta anche una scheda con un indirizzo dove va il nome o il posto.
-- Risponde true se la scheda è già sul sito, false se aspetta. A chi manda una scheda sospetta risponde false, come a chiunque aspetti.
-- Le funzioni di prima restano per chi ha il sito già aperto. Quando sospetta nasce true, quello che arriva da lì resta nascosto.
create or replace function public.aggiungi_scheda_protetta(
  scheda uuid,
  nome text,
  citta text default '',
  descrizione text default '',
  link text default '',
  email text default '',
  email_visibile boolean default false,
  inviti boolean default false,
  informativa text default '',
  vicini bigint[] default null,
  visti bigint default null,
  edizioni integer[] default null,
  ruolo text default '',
  telefono text default '',
  telefono_visibile boolean default false,
  proposta uuid default null,
  tolti bigint[] default null,
  miele text default '',
  secondi integer default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  cod uuid := md5($1::text)::uuid;
  dubbia boolean := coalesce(btrim($18), '') <> ''
                 or coalesce($19, 0) < 8
                 or concat_ws(' ', $2, $3) ~* '(https?:|www\.|@)'
                 or coalesce($13, '') ~* '(https?:|www\.)';
  nuova boolean;
  subito boolean;
  vis boolean;
begin
  nuova := not exists (select 1 from public.persone p where p.id = cod and p.utente is null);
  perform public.aggiungi_scheda_affinita($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16, $17);
  select i.subito_visibili into subito from public.impostazioni i;
  -- la stessa scheda mandata di nuovo entro un'ora: l'approvazione resta com'era, a meno che adesso sia sospetta
  update public.persone as p
     set sospetta = dubbia,
         approvata = case when dubbia then false when nuova then coalesce(subito, false) else p.approvata end
   where p.id = cod and p.utente is null and p.creata >= now() - interval '1 hour'
  returning p.approvata into vis;
  if not found then
    select p.approvata into vis from public.persone p where p.id = cod and p.utente is null;
  end if;
  return coalesce(vis, false);
end;
$$;
revoke all on function public.aggiungi_scheda_protetta(uuid, text, text, text, text, text, boolean, boolean, text, bigint[], bigint, integer[], text, text, boolean, uuid, bigint[], text, integer) from public;
grant execute on function public.aggiungi_scheda_protetta(uuid, text, text, text, text, text, boolean, boolean, text, bigint[], bigint, integer[], text, text, boolean, uuid, bigint[], text, integer) to anon, authenticated;

-- ── l'avviso per email ───────────────────────────────────────────────────────
-- Una mail alla volta, e non più di una ogni dieci minuti e di trenta in un giorno: se le schede arrivano a raffica, nella posta ne arriva una
-- che le conta tutte. Il conto vale anche per i tentativi non riusciti.
create table if not exists public.avvisi_turno (
  una boolean primary key default true check (una),
  ultimo timestamptz not null default '-infinity',
  giorno date not null default current_date,
  quante integer not null default 0
);
insert into public.avvisi_turno (una) values (true) on conflict (una) do nothing;
alter table public.avvisi_turno enable row level security;   -- nessuna regola: da fuori non si legge e non si scrive
revoke all on public.avvisi_turno from anon, authenticated;
comment on table public.avvisi_turno is 'Quando è partito l''ultimo avviso per email e quanti oggi. Una riga sola';

-- c'è qualcosa da dire? Di norma: una scheda non sospetta di cui non è ancora partito l'avviso.
-- Con promemoria (una volta al giorno): qualunque scheda ancora da leggere, sospette comprese, di cui non si parla da venti ore.
create or replace function public.avvisi_da_dire(promemoria boolean default false)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.persone p
                  where p.letta is null and p.rifiutata is null
                    and case when $1 then p.avvisata is null or p.avvisata < now() - interval '20 hours'
                             else p.avvisata is null and not p.sospetta end)
$$;

-- la chiama il database, ogni due minuti. Se non c'è niente da dire o è presto si ferma qui, senza svegliare nessuno
create or replace function public.avvisi_sveglia(promemoria boolean default false)
returns boolean language plpgsql security definer set search_path = ''
as $$
begin
  if not public.avvisi_da_dire($1)
     or exists (select 1 from public.avvisi_turno t where t.ultimo > now() - interval '10 minutes' or (t.giorno = current_date and t.quante >= 30)) then
    return false;
  end if;
  perform net.http_post(
    url := 'https://cvhdhqjcsxaplzylhdww.supabase.co/functions/v1/avvisa',
    headers := jsonb_build_object('Content-Type', 'application/json',
      'x-codice', (select s.decrypted_secret from vault.decrypted_secrets s where s.name = 'sentai_siti')),   -- lo stesso codice di «siti» (siti.sql)
    body := jsonb_build_object('promemoria', coalesce($1, false)),
    timeout_milliseconds := 5000);
  return true;
end;
$$;

-- la funzione «avvisa» prende il turno e riceve i conti. Niente da dire, o troppo presto: risponde vuoto
--   nuove      i numeri delle schede di cui parla questa mail
--   attesa     quante aspettano l'approvazione, senza le sospette
--   online     quante sono già sul sito e non le hai ancora lette
--   sospette   quante sono nascoste perché sospette
create or replace function public.avvisi_prendi(promemoria boolean default false)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  nuove bigint[];
begin
  perform pg_advisory_xact_lock(hashtext('sentai.avvisi'));   -- una alla volta
  if not public.avvisi_da_dire($1) then return null; end if;
  update public.avvisi_turno t
     set ultimo = now(), quante = case when t.giorno = current_date then t.quante + 1 else 1 end, giorno = current_date
   where t.ultimo <= now() - interval '10 minutes' and (t.giorno <> current_date or t.quante < 30);
  if not found then return null; end if;
  nuove := array(select p.n from public.persone p
                  where p.letta is null and p.rifiutata is null
                    and case when $1 then p.avvisata is null or p.avvisata < now() - interval '20 hours'
                             else p.avvisata is null and not p.sospetta end
                  order by p.n limit 500);
  return jsonb_build_object(
    'nuove', to_jsonb(nuove),
    'attesa', (select count(*) from public.persone p where p.letta is null and p.rifiutata is null and not p.approvata and not p.sospetta),
    'online', (select count(*) from public.persone p where p.letta is null and p.rifiutata is null and p.approvata),
    'sospette', (select count(*) from public.persone p where p.letta is null and p.rifiutata is null and p.sospetta));
end;
$$;

-- a chi va il magic link: le email, confermate, di chi sta tra gli amministratori. Le legge solo la funzione «avvisa»
create or replace function public.avvisi_destinatari()
returns text[] language sql stable security definer set search_path = ''
as $$
  select coalesce(array_agg(u.email::text order by u.email), '{}')
    from public.amministratori a join auth.users u on u.id = a.utente
   where u.email is not null and u.email_confirmed_at is not null
$$;

-- la mail è partita: di queste schede non si avvisa più (fino al promemoria del giorno dopo, se restano da leggere)
create or replace function public.avvisi_fatto(nuove bigint[])
returns void language sql security definer set search_path = ''
as $$ update public.persone p set avvisata = now() where p.n = any($1) and p.letta is null $$;

-- non c'è nessuno a cui scrivere: si riprova tra dieci minuti, senza contarla tra le mail di oggi
create or replace function public.avvisi_rimanda()
returns void language sql security definer set search_path = ''
as $$ update public.avvisi_turno t set ultimo = now() where t.una $$;

-- quello che la mail dice delle schede: solo ciò che è, o diventerà, pubblico, come nella pagina di revisione. Niente link, email o telefono.
-- Serve solo quando la mail la scriviamo noi (vedi «la mail scritta da noi», più sotto). In più sito: quante schede sono sul sito.
-- Con prova: le ultime tre schede già sul sito, per vedere com'è la mail senza aspettarne una vera.
create or replace function public.avvisi_schede(nuove bigint[], prova boolean default false)
returns jsonb language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'schede', coalesce((select jsonb_agg(jsonb_build_object('n', p.n, 'nome', p.nome, 'ruolo', p.ruolo, 'citta', p.citta, 'descrizione', p.descrizione,
                                           'edizioni', p.edizioni, 'online', p.approvata, 'sospetta', p.sospetta, 'creata', p.creata) order by p.n)
                          from public.persone p
                         where case when coalesce($2, false) then p.n in (select q.n from public.persone q where q.approvata order by q.n desc limit 3)
                                    else p.n = any($1) and p.letta is null and p.rifiutata is null end), '[]'::jsonb),
    'sito', (select count(*) from public.persone p where p.approvata))
$$;

-- una prova, a mano dal pannello. Senza niente: la funzione «avvisa» compone la mail e la restituisce, senza spedirla e senza creare link.
-- Con true: la spedisce davvero a chi sta tra gli amministratori, con un link vero. Non tocca il turno e non segna nessuna scheda.
-- Risponde il numero della richiesta: la risposta si legge dopo qualche secondo con
--   select status_code, content from net._http_response where id = NUMERO;
create or replace function public.avvisi_prova(manda boolean default false)
returns bigint language sql security definer set search_path = ''
as $$
  select net.http_post(
    url := 'https://cvhdhqjcsxaplzylhdww.supabase.co/functions/v1/avvisa',
    headers := jsonb_build_object('Content-Type', 'application/json',
      'x-codice', (select s.decrypted_secret from vault.decrypted_secrets s where s.name = 'sentai_siti')),
    body := jsonb_build_object('prova', case when coalesce($1, false) then 'manda' else 'anteprima' end),
    timeout_milliseconds := 20000)
$$;

revoke all on function public.avvisi_da_dire(boolean), public.avvisi_sveglia(boolean), public.avvisi_prendi(boolean), public.avvisi_destinatari(), public.avvisi_fatto(bigint[]), public.avvisi_rimanda(),
  public.avvisi_schede(bigint[], boolean), public.avvisi_prova(boolean)
  from public, anon, authenticated;
grant execute on function public.avvisi_prendi(boolean), public.avvisi_destinatari(), public.avvisi_fatto(bigint[]), public.avvisi_rimanda(), public.avvisi_schede(bigint[], boolean) to service_role;   -- solo la funzione «avvisa»

-- ── la pagina di revisione ───────────────────────────────────────────────────
-- Le tre funzioni qui sotto rispondono solo a chi ha fatto l'accesso e sta tra gli amministratori (statistiche.sql): chi cura l'archivio.
-- Prima il link della mail portava una chiave sua, e valeva per chiunque lo avesse. Quella strada non c'è più, e qui si toglie quello che ne resta.
drop function if exists public.revisione_leggi(text);
drop function if exists public.revisione_decidi(text, bigint, boolean, text);
drop function if exists public.revisione_sospette(text);
drop function if exists public.revisione_valida(text);
drop function if exists public.avvisi_chiave(text);
drop table if exists public.revisione_chiavi;

-- l'impronta di quello che si legge di una scheda: se cambia mentre la stai leggendo, il pulsante non decide una scheda che non hai visto
create or replace function public.revisione_impronta(p public.persone)
returns text language sql stable set search_path = ''
as $$
  select md5(concat_ws('|', p.nome, p.ruolo, p.citta, p.descrizione, p.link, coalesce(p.email_pubblica, ''), coalesce(p.telefono_pubblico, ''), coalesce(p.edizioni::text, '')))
$$;
revoke all on function public.revisione_impronta(public.persone) from public, anon, authenticated;

-- le schede da leggere, così come si vedranno: solo quello che è, o diventerà, pubblico. L'email e il telefono riservati qui non passano.
-- PT401: la pagina riceve un 401 e chiede di entrare
create or replace function public.revisione_leggi()
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.sono_amministratore() then
    raise exception 'non autorizzato' using errcode = 'PT401';
  end if;
  return jsonb_build_object(
    'subito', (select i.subito_visibili from public.impostazioni i),
    'schede', coalesce((select jsonb_agg(jsonb_build_object(
        'n', p.n, 'nome', p.nome, 'ruolo', p.ruolo, 'citta', p.citta, 'descrizione', p.descrizione, 'link', p.link, 'edizioni', p.edizioni,
        'email', p.email_pubblica, 'telefono', p.telefono_pubblico, 'online', p.approvata, 'sospetta', p.sospetta,
        'creata', p.creata, 'impronta', public.revisione_impronta(p)) order by p.n)
      from public.persone p
     where p.n in (select q.n from public.persone q where q.letta is null and q.rifiutata is null order by q.n limit 300)), '[]'::jsonb));   -- al massimo trecento alla volta
end;
$$;

-- una decisione. Risponde: fatto · cambiata (la scheda non è più quella che hai letto: rileggila) · gia (era già decisa, o non c'è più)
-- Dopo la decisione il codice con cui chi l'ha mandata poteva correggerla entro un'ora non vale più: una scheda approvata non cambia da sola.
create or replace function public.revisione_decidi(numero bigint, approva boolean, impronta text)
returns text language plpgsql security definer set search_path = ''
as $$
declare
  r public.persone;
begin
  if not public.sono_amministratore() then
    raise exception 'non autorizzato' using errcode = 'PT401';
  end if;
  select * into r from public.persone p where p.n = $1 and p.letta is null and p.rifiutata is null for update;
  if not found then return 'gia'; end if;
  if $3 is distinct from public.revisione_impronta(r) then return 'cambiata'; end if;
  update public.persone as p
     set approvata = coalesce($2, false), sospetta = false, letta = now(),
         rifiutata = case when coalesce($2, false) then null else now() end,
         id = case when p.utente is null then gen_random_uuid() else p.id end
   where p.n = $1;
  return 'fatto';
end;
$$;

-- tutte le sospette insieme: rifiutate. Risponde quante
create or replace function public.revisione_sospette()
returns integer language plpgsql security definer set search_path = ''
as $$
declare
  quante integer;
begin
  if not public.sono_amministratore() then
    raise exception 'non autorizzato' using errcode = 'PT401';
  end if;
  update public.persone as p
     set approvata = false, letta = now(), rifiutata = now(),
         id = case when p.utente is null then gen_random_uuid() else p.id end
   where p.sospetta and p.letta is null and p.rifiutata is null;
  get diagnostics quante = row_count;
  return quante;
end;
$$;

revoke all on function public.revisione_leggi(), public.revisione_decidi(bigint, boolean, text), public.revisione_sospette() from public, anon, authenticated;
grant execute on function public.revisione_leggi(), public.revisione_decidi(bigint, boolean, text), public.revisione_sospette() to authenticated;   -- poi decide sono_amministratore

-- ── togliere una scheda, e la pulizia delle rifiutate ────────────────────────
-- Toglie una scheda e tutto quello che c'è su quella persona: l'utente se aveva confermato l'email, la riga, il sito, le connessioni
-- (vanno via con la riga) e il suo numero dalle righe di chi l'aveva tra i vicini. Sono le tre righe in fondo a iscrizione-diretta.sql, in un passo.
create or replace function public.scheda_togli(numero bigint)
returns boolean language plpgsql security definer set search_path = ''
as $$
declare
  u uuid;
begin
  select p.utente into u from public.persone p where p.n = $1;
  if not found then return false; end if;
  if u is not null then delete from auth.users where id = u; end if;
  delete from public.persone p where p.n = $1;
  update public.persone p set vicini = array_remove(p.vicini, $1) where $1 = any(p.vicini);
  return true;
end;
$$;

-- ogni notte: le schede rifiutate da più di trenta giorni si cancellano.
-- Una scheda rifiutata e poi rimessa online a mano non si tocca.
create or replace function public.rifiutate_pulisci()
returns integer language plpgsql security definer set search_path = ''
as $$
declare
  r record;
  quante integer := 0;
begin
  for r in select p.n from public.persone p where p.rifiutata < now() - interval '30 days' and not p.approvata order by p.n limit 500 loop
    perform public.scheda_togli(r.n);
    quante := quante + 1;
  end loop;
  return quante;
end;
$$;

revoke all on function public.scheda_togli(bigint), public.rifiutate_pulisci() from public, anon, authenticated;

-- ── i lavori programmati ─────────────────────────────────────────────────────
-- L'ora è quella di Greenwich: le 8 sono le 9 in Italia d'inverno e le 10 d'estate.
select cron.schedule('sentai-avvisi', '*/2 * * * *', 'select public.avvisi_sveglia()');
select cron.schedule('sentai-promemoria', '0 8 * * *', 'select public.avvisi_sveglia(true)');
select cron.schedule('sentai-rifiutate', '35 4 * * *', 'select public.rifiutate_pulisci()');

-- ── quello che serve fuori da qui ────────────────────────────────────────────
-- Per funzionare, niente: senza una casella la mail la manda Supabase, a chi sta tra gli amministratori.
--
-- La mail scritta da noi (dal 1 gennaio 2027, scelta di Marco: un titolo che dice chi si è aggiunto, e l'essenziale di ogni scheda).
-- Serve una casella da cui spedire: quella di sentai.it compresa nel dominio su OVH, senza servizi in più. Nei segreti delle funzioni
-- (Edge Functions → Secrets) vanno l'indirizzo e la password della casella: POSTA_UTENTE e POSTA_PASSWORD. Li scrive chi ha la casella.
-- Da lì in poi ogni avviso parte da quella casella; il link è lo stesso di prima, lo dà Supabase senza mandare la sua mail.
-- Nella mail c'è solo quello che è, o diventerà, pubblico (avvisi_schede): mai link, email o telefono. L'immagine della scritta
-- la prende dal sito (assets/sentai-mail.png). Se la nostra mail non parte, per quel destinatario parte quella di Supabase.
-- Vedere com'è, senza spedire niente, e poi leggere la risposta:
--   select public.avvisi_prova();
--   select status_code, content from net._http_response order by id desc limit 1;
-- Mandarsi una prova vera, con le ultime tre schede già sul sito:
--   select public.avvisi_prova(true);
-- Tornare alla mail di Supabase: togliere POSTA_PASSWORD dai segreti.
-- La mail che la pagina di revisione manda quando il link è scaduto resta quella di Supabase.
--
-- Con la posta di Supabase com'è nel piano gratuito (il ripiego):
--   · il testo della mail è quello di Supabase, in inglese («Your sign-in link»)
--   · ne partono poche all'ora, e solo verso indirizzi di persone che fanno parte del progetto su Supabase
--   · il link vale un'ora (Authentication → Emails, «Email OTP Expiration») e una volta sola
-- Se una mail non parte la funzione riprova da sola dopo dieci minuti. Sulla pagina si entra comunque: scrivendo l'email ne arriva un altro, e chi ricorda la password può usarla.
-- Testo e oggetto della mail non si possono cambiare. Questo progetto è nato dopo il 3 giugno 2026:
-- con il piano gratuito e la posta di Supabase i modelli non si possono cambiare. Per cambiarli serve un servizio di posta
-- collegato (SMTP, oppure il Send Email hook), o un piano a pagamento. Lo stesso servizio serve per scrivere a chi non è del progetto.
-- Tra i Redirect URLs del progetto deve esserci l'indirizzo della pagina: https://sentai.it/revisione.html (il 30 dicembre 2026 era accettato).

-- ── per lavorarci dal pannello ───────────────────────────────────────────────
-- Far aspettare le schede nuove finché non le approvi (true: escono subito). Dal 31 dicembre 2026 è così, per scelta di Marco:
-- chi si iscrive legge «Scheda arrivata» e la scheda compare solo dopo «Approva».
--   update public.impostazioni set subito_visibili = false;
--
-- Le schede da leggere, come le vede la pagina:
--   select n, nome, ruolo, citta, approvata, sospetta, avvisata, creata from public.persone where letta is null and rifiutata is null order by n;
-- Approvare o rifiutare a mano (NUMERO è la colonna n):
--   update public.persone set approvata = true, sospetta = false, letta = now(), rifiutata = null where n = NUMERO;
--   update public.persone set approvata = false, letta = now(), rifiutata = now() where n = NUMERO;
-- Ripensarci su una rifiutata, prima dei trenta giorni: la prima delle due righe qui sopra.
-- Togliere subito una scheda, senza aspettare i trenta giorni:
--   select public.scheda_togli(NUMERO);
--
-- Farsi mandare adesso una mail con un link nuovo (parte solo se c'è qualcosa da leggere e sono passati dieci minuti dall'ultima):
--   select public.avvisi_sveglia(true);
-- Quando è partita l'ultima, e quante oggi:
--   select * from public.avvisi_turno;
-- Dare o togliere l'accesso a un'altra persona: come per le statistiche, in fondo a statistiche.sql. Chi sta tra gli amministratori
-- riceve l'avviso, legge le schede e le decide.
--
-- ── quando la pagina nuova è online ──────────────────────────────────────────
-- Da qui tutto quello che non passa dai controlli del modulo nasce sospetto, quindi nascosto: le funzioni di prima (aggiungi_scheda,
-- aggiungi_scheda_anni, aggiungi_scheda_completa, aggiungi_scheda_affinita), che da fuori si possono ancora chiamare, e le righe scritte a mano.
-- Fatto il 30 dicembre 2026, con la pagina nuova online. Non va eseguita prima: la pagina di prima chiamava aggiungi_scheda_affinita,
-- e le sue schede sarebbero rimaste tutte nascoste.
-- Chi ha il sito aperto da prima e manda la scheda dopo questa riga la vede «arrivata», e tu la trovi tra le sospette.
alter table public.persone alter column sospetta set default true;
--
-- ── per spegnere ─────────────────────────────────────────────────────────────
-- Solo le mail:
--   select cron.unschedule('sentai-avvisi'); select cron.unschedule('sentai-promemoria');
-- Tornare alla funzione di prima si fa dalla pagina (aggiungi_scheda_affinita in index.html). Se sospetta nasce già true va rimessa a false,
-- altrimenti quello che arriva da lì resta nascosto:
--   alter table public.persone alter column sospetta set default false;
