-- Sentài · archivio delle persone
-- Da eseguire una volta nel progetto Supabase (SQL Editor). Si può rilanciare finché non è stato lanciato iscrizione-diretta.sql:
-- dopo no, perché rimetterebbe la funzione e i permessi di prima e il sito smetterebbe di funzionare. Il blocco qui sotto lo impedisce.
--
-- Come funziona
--   1. Chi si aggiunge scrive il modulo e lascia la propria email. La pagina chiede a Supabase Auth di mandargli un link.
--      I testi del modulo viaggiano con la richiesta e restano, in attesa, tra i dati dell'utente (auth.users e auth.identities).
--   2. La persona apre il link, torna sul sito e conferma. Con l'email verificata rivede la scheda, la corregge se vuole,
--      mette le spunte e la manda: solo adesso la pagina scrive la riga in `persone`. Una riga per email, non di più.
--      A scheda salvata la copia rimasta in attesa viene tolta (trigger persone_pulisci_copia, più sotto).
--   3. La riga nasce con approvata = false. Compare sul sito quando la metti a true dalla tabella (Table Editor).
--
-- Chi legge cosa
--   · chiunque: solo le righe approvate, e solo le colonne pubbliche
--   · la persona stessa (dopo la conferma): anche la propria riga non ancora approvata
--   · l'email vera sta in auth.users e non si legge da fuori. In `persone` finisce in email_pubblica
--     solo se la persona ha scelto di mostrarla (email_visibile)

do $$
begin
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'persone' and column_name = 'utente') then
    raise exception 'iscrizione-diretta.sql è già stato lanciato: questo file non va rilanciato';
  end if;
end;
$$;

create table if not exists public.persone (
  id uuid primary key default auth.uid() references auth.users (id) on delete cascade,
  n bigint generated always as identity unique,          -- ordine di arrivo
  nome text not null check (char_length(btrim(nome)) between 2 and 60),
  citta text not null default '' check (char_length(citta) <= 40),
  stato text not null default 'resta' check (stato in ('resta', 'via')),
  descrizione text not null default '' check (char_length(descrizione) <= 400),
  link text not null default '' check (char_length(link) <= 160),
  email_visibile boolean not null default false,
  email_pubblica text,                                    -- la riempie il trigger qui sotto, non la persona
  consenso timestamptz not null default now(),            -- quando, confermata l'email, ha messo le spunte e mandato la scheda: l'ora la segna il database
  inviti boolean not null default false,                  -- ha chiesto gli inviti ai prossimi incontri (spunta facoltativa)
  informativa text not null default '' check (char_length(informativa) <= 20), -- la versione dell'informativa che ha letto
  approvata boolean not null default false,               -- la metti a true tu
  creata timestamptz not null default now()
);

-- per chi ha già lanciato la versione di prima: le due colonne dei consensi, aggiunte senza toccare le righe che ci sono
alter table public.persone add column if not exists inviti boolean not null default false;
alter table public.persone add column if not exists informativa text not null default '' check (char_length(informativa) <= 20);

comment on table public.persone is 'Le schede dell''archivio di Sentài. Una riga per persona, legata alla sua email verificata.';
comment on column public.persone.approvata is 'true = la scheda è visibile sul sito';
comment on column public.persone.consenso is 'Quando la persona, confermata l''email, ha messo le spunte e mandato la scheda. È la prova del consenso a pubblicare';
comment on column public.persone.inviti is 'true = ha acconsentito a ricevere per email gli inviti agli incontri. Si scrive solo a chi ha true';
comment on column public.persone.informativa is 'Versione dell''informativa letta al momento del consenso (PRIV_V in index.html)';

-- l'email pubblica è sempre quella verificata, e solo se la persona vuole mostrarla.
-- Una scheda nasce solo da un'email confermata: lo controlla qui il database, non solo le impostazioni di Supabase Auth
-- (se un giorno «Confirm email» venisse spento o gli accessi anonimi accesi, la regola resta).
create or replace function public.persone_email()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  e text;
  conf timestamptz;
begin
  select u.email, u.email_confirmed_at into e, conf from auth.users u where u.id = new.id;
  if tg_op = 'INSERT' and (e is null or conf is null) then
    raise exception 'email non confermata' using errcode = '42501';
  end if;
  new.email_pubblica := case when new.email_visibile then e else null end;
  return new;
end;
$$;

drop trigger if exists persone_email on public.persone;
create trigger persone_email
  before insert or update on public.persone
  for each row execute function public.persone_email();

-- la funzione serve solo al trigger: da fuori non la deve poter richiamare nessuno
revoke execute on function public.persone_email() from public, anon, authenticated;

-- quando la scheda viene salvata, la copia del primo modulo rimasta tra i dati dell'utente non serve più: si toglie.
-- Restano solo le voci che Supabase Auth mette da sé (email, email_verified, phone_verified, sub).
create or replace function public.persone_pulisci_copia()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  k text[] := array['nome','citta','stato','descrizione','link','email_visibile','inviti','informativa'];
begin
  begin
    update auth.users set raw_user_meta_data = coalesce(raw_user_meta_data, '{}'::jsonb) - k where id = new.id;
    update auth.identities set identity_data = coalesce(identity_data, '{}'::jsonb) - k where user_id = new.id;
  exception when others then
    -- la pulizia non deve mai impedire il salvataggio della scheda: resta solo una riga nei log
    raise warning 'sentai: copia del modulo non tolta per % (%)', new.id, sqlerrm;
  end;
  return null;
end;
$$;

revoke execute on function public.persone_pulisci_copia() from public, anon, authenticated;

drop trigger if exists persone_pulisci_copia on public.persone;
create trigger persone_pulisci_copia
  after insert on public.persone
  for each row execute function public.persone_pulisci_copia();

-- permessi: prima si toglie tutto, poi si concede colonna per colonna
alter table public.persone enable row level security;

revoke all on public.persone from anon, authenticated;

grant select (n, nome, citta, stato, descrizione, link, email_pubblica, creata)
  on public.persone to anon;
grant select (id, n, nome, citta, stato, descrizione, link, email_pubblica, email_visibile, approvata, creata)
  on public.persone to authenticated;
-- inviti e informativa si scrivono ma da fuori non si leggono: chi ha chiesto gli inviti lo sai solo tu
grant insert (nome, citta, stato, descrizione, link, email_visibile, inviti, informativa)
  on public.persone to authenticated;

drop policy if exists "chiunque legge le schede approvate" on public.persone;
create policy "chiunque legge le schede approvate"
  on public.persone for select
  to anon, authenticated
  using (approvata);

drop policy if exists "ognuno legge la propria scheda" on public.persone;
create policy "ognuno legge la propria scheda"
  on public.persone for select
  to authenticated
  using (id = (select auth.uid()));

drop policy if exists "ognuno aggiunge la propria scheda" on public.persone;
create policy "ognuno aggiunge la propria scheda"
  on public.persone for insert
  to authenticated
  with check (id = (select auth.uid()));

-- nessuna regola per modificare o cancellare da fuori: lo fai tu, su richiesta della persona, con i comandi qui sotto

-- ── le schede da leggere ─────────────────────────────────────────────────────
-- Nessuno ti avvisa di una nuova iscrizione: le schede in attesa si guardano da qui (SQL Editor).
--
-- Dopo iscrizione-diretta.sql «Da leggere» e «Non pubblicarla» cambiano: vedi la nota più sotto. Questi non trovano chi si è aggiunto senza conferma.
-- Da leggere (in attesa di approvazione, con l'email per poter scrivere alla persona):
--   select p.n, p.nome, p.citta, p.stato, p.descrizione, p.link, p.email_visibile, u.email, p.creata
--     from public.persone p join auth.users u on u.id = p.id where not p.approvata order by p.creata;
--
-- Approvare una scheda (NUMERO è la colonna n), oppure dal Table Editor mettendo approvata a true:
--   update public.persone set approvata = true where n = NUMERO;
--
-- Non pubblicarla: si cancella l'utente, come per una richiesta di cancellazione (vedi sotto).
--   delete from auth.users where id = (select id from public.persone where n = NUMERO);

-- ── quando una persona scrive per i suoi dati ────────────────────────────────
-- L'informativa promette una risposta entro un mese. Tutto si fa dal SQL Editor, con l'indirizzo della persona
-- al posto di persona@esempio.it. Prima di agire controlla che la richiesta arrivi da quell'indirizzo.
--
-- Vedere tutto quello che c'è su di lei (diritto di accesso: il risultato si copia nella risposta):
--   select u.email, u.created_at, u.email_confirmed_at, u.raw_user_meta_data, i.identity_data, p.*
--     from auth.users u left join auth.identities i on i.user_id = u.id left join public.persone p on p.id = u.id
--    where u.email = 'persona@esempio.it';
-- Chi non ha ancora una scheda ha i testi della prima richiesta in due posti, uguali: raw_user_meta_data e identity_data.
-- Chi ha una scheda non li ha più (li toglie il trigger persone_pulisci_copia): lì restano solo le voci di Supabase.
--
-- Correggere la scheda: dal Table Editor, sulla riga di persone.
--
-- Togliere la scheda e cancellare tutto (cancellazione, o ritiro del consenso a pubblicare):
--   delete from auth.users where email = 'persona@esempio.it';
-- Va cancellato l'utente, non la riga di persone: con lui spariscono da sole la riga, l'identità e i permessi aperti.
-- Cancellando solo la riga resterebbe la sua email tra i dati dell'utente.
--
-- Non mandare più gli inviti (ritiro di quel solo consenso, la scheda resta):
--   update public.persone set inviti = false where id = (select id from auth.users where email = 'persona@esempio.it');
--
-- A chi puoi mandare gli inviti: solo a chi ha messo la spunta. Agli altri no, nemmeno una volta.
--   select u.email, p.nome from public.persone p join auth.users u on u.id = p.id where p.inviti order by p.n;
-- Gli indirizzi vanno in copia nascosta (Ccn), mai in chiaro, e ogni invito dice come non riceverne più.
--
-- Una scheda che decidi di non pubblicare va cancellata entro trenta giorni, come sopra (lo dice l'informativa).
--
-- Dopo iscrizione-diretta.sql (iscrizione senza conferma per mail) l'email sta nella colonna email di persone, non verificata,
-- e chi si è aggiunto così non ha un utente. I comandi diventano questi. Regole su chi può chiedere cosa: PRIVACY.md.
--   Vedere tutto:            select * from public.persone where email = 'persona@esempio.it';   (oppure where n = NUMERO)
--   Togliere tutto:          le due righe in fondo a iscrizione-diretta.sql
--   Basta inviti:            update public.persone set inviti = false where n = NUMERO;
--   Togliere solo l'email, due righe in quest'ordine (con la prima da sola a chi l'aveva confermata tornerebbe):
--                            update public.persone set utente = null, email = null, email_visibile = false, inviti = false where n = NUMERO;
--                            delete from auth.users where id = (select id from public.persone where n = NUMERO);
--   Da leggere:              select n, nome, citta, descrizione, link, email, email_visibile, inviti, creata from public.persone where not approvata order by n;
--   Non pubblicarla:         le due righe in fondo a iscrizione-diretta.sql
--   A chi mandare gli inviti: select email, nome from public.persone where inviti and email is not null order by n;
--
-- Le persone vicine (colonne vicini e visti) sono pubbliche: nella mappa e nelle due schede. L'informativa promette che un
-- legame si toglie se una delle due persone lo chiede. Il legame sta nella riga di chi dei due è arrivato dopo (NUMERO_DOPO):
--   Togliere un legame:      update public.persone set vicini = array_remove(coalesce(vicini, '{}'), NUMERO_PRIMA),
--                            visti = greatest(coalesce(visti, 0), NUMERO_PRIMA) where n = NUMERO_DOPO;
-- Vale anche per i legami messi dal sito da solo. NUMERO_DOPO è il più alto dei due.
-- Se il legame l'aveva messo il sito da solo, possono sparire anche altri «Vicino a» con numeri più bassi: il sito smette di proporli per quella scheda.
--   Dopo aver tolto una scheda, il suo numero non deve restare nelle righe degli altri:
--                            update public.persone set vicini = array_remove(vicini, NUMERO) where NUMERO = any(vicini);

-- pulizia: le richieste mai confermate spariscono dopo trenta giorni (lo dice anche l'informativa).
-- Serve l'estensione pg_cron: Database → Extensions → pg_cron. Se non è attiva, queste righe danno errore e si possono saltare.
create extension if not exists pg_cron;
select cron.schedule(
  'sentai-pulizia-non-confermate',
  '15 4 * * *',
  $$delete from auth.users where email_confirmed_at is null and created_at < now() - interval '30 days'$$
);

-- seconda pulizia: chi ha confermato l'email ma è rimasto senza scheda (conferma aperta e mai completata, o salvataggio
-- non riuscito) sparisce dopo trenta giorni dall'ultima volta che ha aperto un link di conferma. Chi ha una scheda non viene toccato.
select cron.schedule(
  'sentai-pulizia-senza-scheda',
  '25 4 * * *',
  $$delete from auth.users u where u.email_confirmed_at is not null and coalesce(u.last_sign_in_at, u.email_confirmed_at) < now() - interval '30 days' and not exists (select 1 from public.persone p where p.id = u.id)$$
);
