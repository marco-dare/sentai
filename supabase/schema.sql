-- Sentài · archivio delle persone
-- Da eseguire una volta nel progetto Supabase (SQL Editor). Si può rilanciare: non cancella niente.
--
-- Come funziona
--   1. Chi si aggiunge scrive il modulo e lascia la propria email. La pagina chiede a Supabase Auth di mandargli un link.
--      I dati del modulo viaggiano con la richiesta e restano, in attesa, tra i dati dell'utente (auth.users).
--   2. La persona apre il link, torna sul sito e conferma. Solo adesso, con l'email verificata, la pagina scrive
--      la riga in `persone`. Una riga per email, non di più.
--   3. La riga nasce con approvata = false. Compare sul sito quando la metti a true dalla tabella (Table Editor).
--
-- Chi legge cosa
--   · chiunque: solo le righe approvate, e solo le colonne pubbliche
--   · la persona stessa (dopo la conferma): anche la propria riga non ancora approvata
--   · l'email vera sta in auth.users e non si legge da fuori. In `persone` finisce in email_pubblica
--     solo se la persona ha scelto di mostrarla (email_visibile)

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
  consenso timestamptz not null default now(),            -- quando ha accettato l'informativa
  approvata boolean not null default false,               -- la metti a true tu
  creata timestamptz not null default now()
);

comment on table public.persone is 'Le schede dell''archivio di Sentài. Una riga per persona, legata alla sua email verificata.';
comment on column public.persone.approvata is 'true = la scheda è visibile sul sito';

-- l'email pubblica è sempre quella verificata, e solo se la persona vuole mostrarla
create or replace function public.persone_email()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.email_pubblica := case
    when new.email_visibile then (select u.email from auth.users u where u.id = new.id)
    else null
  end;
  return new;
end;
$$;

drop trigger if exists persone_email on public.persone;
create trigger persone_email
  before insert or update on public.persone
  for each row execute function public.persone_email();

-- la funzione serve solo al trigger: da fuori non la deve poter richiamare nessuno
revoke execute on function public.persone_email() from public, anon, authenticated;

-- permessi: prima si toglie tutto, poi si concede colonna per colonna
alter table public.persone enable row level security;

revoke all on public.persone from anon, authenticated;

grant select (n, nome, citta, stato, descrizione, link, email_pubblica, creata)
  on public.persone to anon;
grant select (id, n, nome, citta, stato, descrizione, link, email_pubblica, email_visibile, approvata, creata)
  on public.persone to authenticated;
grant insert (nome, citta, stato, descrizione, link, email_visibile)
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

-- nessuna regola per modificare o cancellare: per ora lo fai tu dalla tabella, su richiesta della persona

-- pulizia: le richieste mai confermate spariscono dopo trenta giorni (lo dice anche l'informativa).
-- Serve l'estensione pg_cron: Database → Extensions → pg_cron. Se non è attiva, queste righe danno errore e si possono saltare.
create extension if not exists pg_cron;
select cron.schedule(
  'sentai-pulizia-non-confermate',
  '15 4 * * *',
  $$delete from auth.users where email_confirmed_at is null and created_at < now() - interval '30 days'$$
);
