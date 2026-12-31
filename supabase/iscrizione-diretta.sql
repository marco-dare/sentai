-- Sentài · iscrizione diretta, senza conferma per email
-- Da eseguire una volta nel progetto Supabase, dopo schema.sql. Si può rilanciare: non cancella nessuna scheda.
--
-- Come funziona
--   1. Chi si aggiunge compila il modulo e lo manda. La pagina chiama la funzione aggiungi_scheda, che controlla e salva.
--   2. La scheda è nel database in quel momento. Compare sul sito subito, oppure dopo che l'hai approvata:
--      lo decidi tu con una spunta (vedi «i due interruttori»).
--   3. L'email è facoltativa e nessuno la verifica. Sta nella colonna email, che da fuori non si legge.
--
-- La strada con la conferma per email resta com'era e funziona ancora: la sceglie la pagina, con POSTA in index.html.
-- Le schede che ci sono già non cambiano.

-- ── le colonne nuove ─────────────────────────────────────────────────────────
-- utente: chi ha confermato l'email ha un utente in Supabase Auth, chi si aggiunge direttamente no (resta vuota).
-- Prima il legame stava su id, e senza un utente non si poteva salvare niente.
alter table public.persone add column if not exists utente uuid;
alter table public.persone add column if not exists email text check (char_length(email) <= 120);

-- stato (resta / via) non si chiede più: le schede nuove lo lasciano vuoto e il sito non lo mostra. La colonna resta per non toccare
-- quelle che ci sono già.
alter table public.persone alter column stato drop not null;
alter table public.persone alter column stato drop default;

-- i link ora sono fino a quattro, ognuno nel suo campo: in 160 caratteri non ci stavano
alter table public.persone drop constraint if exists persone_link_check;
alter table public.persone add constraint persone_link_check check (char_length(link) <= 500);
alter table public.persone drop constraint if exists persone_descrizione_check;
alter table public.persone add constraint persone_descrizione_check check (char_length(descrizione) <= 800);   -- come maxlength in index.html

-- vicini: mentre si scrive di sé la pagina propone delle persone, e chi si aggiunge può toglierle. Qui restano i numeri (colonna n)
-- di quelle che ha tenuto. visti: il numero dell'ultima scheda che c'era in quel momento. Con chi arriva dopo il legame lo calcola il sito.
-- Se approvi a mano, vai in ordine di numero: una scheda pubblicata dopo altre più recenti non si collega a chi si è aggiunto nel frattempo.
-- Tutte e due vuote, come nelle schede di prima: calcola tutto il sito.
alter table public.persone add column if not exists vicini bigint[] check (cardinality(vicini) <= 12);
alter table public.persone add column if not exists visti bigint;
grant select (vicini, visti) on public.persone to anon, authenticated;
comment on column public.persone.vicini is 'I numeri delle persone vicine che ha tenuto tra quelle proposte';
comment on column public.persone.visti is 'Il numero dell''ultima scheda pubblicata quando si è aggiunta';

do $$
begin
  if exists (select 1 from pg_constraint where conname = 'persone_id_fkey' and conrelid = 'public.persone'::regclass) then
    update public.persone set utente = id where utente is null;
    alter table public.persone drop constraint persone_id_fkey;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'persone_utente_fkey' and conrelid = 'public.persone'::regclass) then
    alter table public.persone add constraint persone_utente_fkey
      foreign key (utente) references auth.users (id) on delete cascade;
  end if;
end;
$$;
alter table public.persone alter column utente set default auth.uid();
create unique index if not exists persone_utente_una on public.persone (utente);   -- una scheda per email confermata, come prima

comment on table public.persone is 'Le schede dell''archivio di Sentài. Una riga per persona.';
comment on column public.persone.utente is 'L''utente con l''email confermata. Vuota per chi si è aggiunto senza conferma';
comment on column public.persone.email is 'L''email lasciata dalla persona. Da fuori non si legge. Verificata solo se utente non è vuota';
comment on column public.persone.consenso is 'Quando la persona ha messo le spunte e mandato la scheda. È la prova del consenso a pubblicare';

-- ── l'email ──────────────────────────────────────────────────────────────────
-- Chi ha un utente: vale solo l'indirizzo confermato, come prima. Chi non ce l'ha: vale quello che ha scritto.
-- email_pubblica, l'unica che si legge da fuori, si riempie solo se la persona ha scelto di mostrarla.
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
  if new.utente is not null then
    select u.email, u.email_confirmed_at into e, conf from auth.users u where u.id = new.utente;
    if tg_op = 'INSERT' and (e is null or conf is null) then
      raise exception 'email non confermata' using errcode = '42501';
    end if;
    new.email := e;
  end if;
  new.email_pubblica := case when new.email_visibile then nullif(new.email, '') else null end;
  return new;
end;
$$;
revoke execute on function public.persone_email() from public, anon, authenticated;

update public.persone set email = email where utente is not null and email is null;   -- fa passare le schede già presenti dalla regola qui sopra

-- ── i due interruttori ───────────────────────────────────────────────────────
-- Una riga sola, con due spunte da accendere e spegnere in Table Editor → impostazioni:
--   iscrizioni_aperte   si può aggiungere una scheda dal sito, senza conferma per email
--   subito_visibili     la scheda compare appena mandata. Spenta: la scheda aspetta che tu metta approvata a true
-- Valgono dal momento in cui li cambi, senza toccare la pagina. Le schede già arrivate non cambiano.
-- Online subito_visibili è spento dal 31 dicembre 2026: le schede aspettano l'approvazione (supabase/approvazione.sql).
-- La strada con la conferma per email non li guarda: se un giorno la riaccendi (POSTA in index.html), si chiude da Authentication,
-- spegnendo le nuove registrazioni. Le schede che arrivano da lì aspettano sempre l'approvazione.
create table if not exists public.impostazioni (
  una boolean primary key default true check (una),
  iscrizioni_aperte boolean not null default true,
  subito_visibili boolean not null default true
);
insert into public.impostazioni (una) values (true) on conflict (una) do nothing;
alter table public.impostazioni enable row level security;   -- nessuna regola: da fuori non si legge e non si scrive
revoke all on public.impostazioni from anon, authenticated;
comment on table public.impostazioni is 'I due interruttori delle iscrizioni. Una riga sola';

-- ── aggiungere una scheda ────────────────────────────────────────────────────
-- È l'unica porta per chi non ha confermato un'email: la tabella resta chiusa.
-- Risponde true se la scheda è già visibile sul sito, false se aspetta l'approvazione.
-- `scheda` è un codice a caso scelto dalla pagina: se la risposta si perde e la persona ripreme il pulsante, la scheda non entra
-- due volte. Entro un'ora viene aggiornata con quello che c'è scritto adesso, così una correzione o una spunta tolta non si perdono.
-- Nel database il codice non resta: id è la sua impronta (md5), e chi legge id non può risalire al codice e cambiare la scheda di un altro.
-- I freni: 120 schede in un'ora e 2000 in tutto, contando quelle senza conferma. Se vi aspettate di più, alzateli prima.
-- PT403 e PT429 sono i codici con cui il servizio risponde 403 (chiuse) e 429 (troppe): la pagina li riconosce.
create or replace function public.aggiungi_scheda(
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
  visti bigint default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  imp public.impostazioni;
  cod uuid := md5(aggiungi_scheda.scheda::text)::uuid;
  quando timestamptz;
  nuova boolean;
  posta text := lower(btrim(coalesce(aggiungi_scheda.email, '')));
  vis boolean;
  ultima bigint;
  tenuti bigint[];
begin
  if cod is null then
    raise exception 'manca il codice della scheda' using errcode = '23514';
  end if;
  perform pg_advisory_xact_lock(hashtext('sentai.aggiungi_scheda'));   -- una alla volta: senza, chi manda a raffica scavalca il tetto

  select p.approvata, p.creata into vis, quando from public.persone p where p.id = cod and p.utente is null;
  nuova := not found;
  if not nuova and quando < now() - interval '1 hour' then return vis; end if;

  select * into imp from public.impostazioni;
  if nuova then
    if not coalesce(imp.iscrizioni_aperte, false) then
      raise exception 'iscrizioni chiuse' using errcode = 'PT403';
    end if;
    if (select count(*) from public.persone p where p.utente is null and p.creata > now() - interval '1 hour') >= 120
       or (select count(*) from public.persone p where p.utente is null) >= 2000 then
      raise exception 'troppe schede' using errcode = 'PT429';
    end if;
  end if;

  if coalesce(aggiungi_scheda.informativa, '') !~ '^\d{4}-\d{2}-\d{2}$' then
    raise exception 'manca la versione dell''informativa' using errcode = '23514';
  end if;
  if posta <> '' and posta !~ '^[^\s@<>"]+@[^\s@<>"]+\.[a-z]{2,}$' then
    raise exception 'email non valida' using errcode = '23514';
  end if;

  -- delle persone tenute si salvano solo quelle che esistono e sono pubblicate, al massimo dodici
  if aggiungi_scheda.visti is not null then
    select coalesce(max(p.n), 0) into ultima from public.persone p where p.approvata and p.id <> cod;
    ultima := least(greatest(aggiungi_scheda.visti, 0), ultima);
    tenuti := array(select p.n from public.persone p
                     where p.approvata and p.id <> cod and p.n <= ultima and p.n = any(coalesce(aggiungi_scheda.vicini, '{}'))
                     order by p.n limit 12);
  end if;

  if nuova then
    insert into public.persone
      (id, utente, nome, citta, descrizione, link, email, email_visibile, inviti, informativa, approvata, vicini, visti)
    values
      (cod, null, btrim(aggiungi_scheda.nome), btrim(coalesce(aggiungi_scheda.citta, '')),
       btrim(coalesce(aggiungi_scheda.descrizione, '')), btrim(coalesce(aggiungi_scheda.link, '')), nullif(posta, ''),
       coalesce(aggiungi_scheda.email_visibile, false) and posta <> '', coalesce(aggiungi_scheda.inviti, false) and posta <> '',
       aggiungi_scheda.informativa, coalesce(imp.subito_visibili, false), tenuti, ultima)
    returning persone.approvata into vis;
  else   -- la stessa scheda, mandata di nuovo: cambia il contenuto, non il numero e non l'approvazione
    update public.persone as p set
      nome = btrim(aggiungi_scheda.nome), citta = btrim(coalesce(aggiungi_scheda.citta, '')),
      descrizione = btrim(coalesce(aggiungi_scheda.descrizione, '')), link = btrim(coalesce(aggiungi_scheda.link, '')),
      email = nullif(posta, ''), email_visibile = coalesce(aggiungi_scheda.email_visibile, false) and posta <> '',
      inviti = coalesce(aggiungi_scheda.inviti, false) and posta <> '', informativa = aggiungi_scheda.informativa,
      consenso = now(), vicini = tenuti, visti = ultima
    where p.id = cod and p.utente is null;
  end if;
  return vis;
end;
$$;

revoke all on function public.aggiungi_scheda(uuid, text, text, text, text, text, boolean, boolean, text, bigint[], bigint) from public;
grant execute on function public.aggiungi_scheda(uuid, text, text, text, text, text, boolean, boolean, text, bigint[], bigint) to anon, authenticated;

-- ── gli anni di Sentài ───────────────────────────────────────────────────────
-- edizioni: gli anni dei Sentài a cui la persona dice di aver partecipato, toccati nel modulo. Facoltativa: vuota vuol dire «non l'ha detto»,
-- non «non c'era». È un'altra cosa rispetto ad anno (domande.sql), che è l'anno in cui la scheda è entrata in archivio.
-- Se si riaccende la conferma per email serve anche: grant insert (edizioni) on public.persone to authenticated;
alter table public.persone add column if not exists edizioni integer[]
  check (cardinality(edizioni) <= 30 and 2000 <= all (edizioni) and 2100 >= all (edizioni));
grant select (edizioni) on public.persone to anon, authenticated;
comment on column public.persone.edizioni is 'Gli anni dei Sentài a cui ha partecipato, detti dalla persona. Vuota: non l''ha detto';

-- La funzione che chiamava la pagina fino al 29 dicembre 2026. Fa quello che fa aggiungi_scheda, con gli stessi controlli e gli stessi freni, e segna gli anni
-- nella stessa scheda. È tutto un passo solo: se una parte non va, non si salva niente. Dopo un'ora la scheda non cambia più, come là.
-- aggiungi_scheda resta com'è: la usa ancora chi ha aperto il sito prima di questa versione.
create or replace function public.aggiungi_scheda_anni(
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
  edizioni integer[] default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  f alias for $12;   -- edizioni
  vis boolean;
begin
  vis := public.aggiungi_scheda($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11);
  -- in ordine, senza doppioni, e niente anni che devono ancora venire. Nessun anno: resta vuota
  update public.persone as p
     set edizioni = nullif(array(select distinct e.a from unnest(f) as e(a)
                                  where e.a between 2000 and extract(year from now() at time zone 'Europe/Rome')::integer
                                  order by e.a limit 30), '{}'::integer[])
   where p.id = md5($1::text)::uuid and p.utente is null and p.creata >= now() - interval '1 hour';
  return vis;
end;
$$;

revoke all on function public.aggiungi_scheda_anni(uuid, text, text, text, text, text, boolean, boolean, text, bigint[], bigint, integer[]) from public;
grant execute on function public.aggiungi_scheda_anni(uuid, text, text, text, text, text, boolean, boolean, text, bigint[], bigint, integer[]) to anon, authenticated;

-- ── che cosa fai, e il telefono ──────────────────────────────────────────────
-- ruolo: poche parole, si vede nella lista e nella scheda. ruolo_proposto: l'ha scritto chi cura l'archivio per chi c'era già, e la persona
-- non l'ha ancora confermato. Il telefono è come l'email: da fuori si legge solo telefono_pubblico, che si riempie se la persona lo vuole mostrare.
alter table public.persone add column if not exists ruolo text not null default '' check (char_length(ruolo) <= 60);
alter table public.persone add column if not exists ruolo_proposto boolean not null default false;
alter table public.persone add column if not exists telefono text check (telefono ~ '^\+?[0-9]{6,15}$');
alter table public.persone add column if not exists telefono_visibile boolean not null default false;
alter table public.persone add column if not exists telefono_pubblico text;
grant select (ruolo, telefono_pubblico) on public.persone to anon, authenticated;
comment on column public.persone.ruolo is 'Che cosa fa, in poche parole. Si vede nella lista e nella scheda';
comment on column public.persone.ruolo_proposto is 'Il ruolo l''ha scritto chi cura l''archivio e la persona non l''ha ancora confermato';
comment on column public.persone.telefono is 'Il telefono lasciato dalla persona. Da fuori non si legge';
comment on column public.persone.telefono_pubblico is 'Si riempie da sola, solo se la persona ha scelto di mostrare il telefono';

create or replace function public.persone_telefono()
returns trigger language plpgsql set search_path = ''
as $$
begin
  new.telefono_pubblico := case when new.telefono_visibile then new.telefono else null end;
  return new;
end;
$$;
revoke all on function public.persone_telefono() from public, anon, authenticated;
drop trigger if exists persone_telefono on public.persone;
create trigger persone_telefono before insert or update on public.persone
  for each row execute function public.persone_telefono();

-- La funzione che chiama la pagina di oggi: come aggiungi_scheda_anni, più ruolo e telefono. Le altre due restano per chi ha il sito già aperto.
create or replace function public.aggiungi_scheda_completa(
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
  telefono_visibile boolean default false
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  r alias for $13;
  t alias for $14;
  tv alias for $15;
  vis boolean;
  tel text := nullif(regexp_replace(coalesce(t, ''), '[\s().\-]', '', 'g'), '');
begin
  vis := public.aggiungi_scheda_anni($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12);
  update public.persone as p
     set ruolo = btrim(coalesce(r, '')), ruolo_proposto = false,
         telefono = tel, telefono_visibile = coalesce(tv, false) and tel is not null
   where p.id = md5($1::text)::uuid and p.utente is null and p.creata >= now() - interval '1 hour';
  return vis;
end;
$$;
revoke all on function public.aggiungi_scheda_completa(uuid, text, text, text, text, text, boolean, boolean, text, bigint[], bigint, integer[], text, text, boolean) from public;
grant execute on function public.aggiungi_scheda_completa(uuid, text, text, text, text, text, boolean, boolean, text, bigint[], bigint, integer[], text, text, boolean) to anon, authenticated;

-- Una persona conferma il ruolo proposto, o lo cambia (NUMERO è la colonna n):
--   update public.persone set ruolo = 'IL RUOLO', ruolo_proposto = false where n = NUMERO;
-- I ruoli ancora da confermare:
--   select n, nome, ruolo from public.persone where ruolo_proposto order by n;

-- ── per lavorarci dal pannello ───────────────────────────────────────────────
-- Gli arrivi, dal più recente:
--   select n, nome, citta, descrizione, link, email, inviti, approvata, creata from public.persone order by n desc;
--
-- Nascondere subito una scheda dal sito: Table Editor → persone, approvata a false.
-- Chiudere tutto: Table Editor → impostazioni, iscrizioni_aperte a false.
--
-- Correggere una scheda, quando la persona scrive: Table Editor → persone, sulla sua riga.
-- L'email non è verificata: prima di cambiare o togliere, controlla che la richiesta arrivi dall'indirizzo scritto
-- nella scheda. Se nella scheda non c'è un'email, fatti dire qualcosa che solo quella persona può sapere.
--
-- Togliere una scheda e tutto quello che c'è su quella persona (NUMERO è la colonna n). Servono tutte e due le righe,
-- in quest'ordine: la prima cancella chi aveva confermato l'email, la seconda chi si è aggiunto direttamente.
--   delete from auth.users where id = (select utente from public.persone where n = NUMERO);
--   delete from public.persone where n = NUMERO;
-- Poi il suo numero va tolto anche dalle righe di chi l'aveva tenuta tra i vicini:
--   update public.persone set vicini = array_remove(vicini, NUMERO) where NUMERO = any(vicini);
--
-- Togliere solo un legame tra due persone. Sta nella riga di chi ha il numero più alto (NUMERO_DOPO):
--   update public.persone set vicini = array_remove(coalesce(vicini, '{}'), NUMERO_PRIMA),
--          visti = greatest(coalesce(visti, 0), NUMERO_PRIMA) where n = NUMERO_DOPO;
-- Se il legame l'aveva messo il sito da solo, possono sparire anche altri «Vicino a» con numeri più bassi: il sito smette di proporli per quella scheda.
--
-- ── quando la pagina nuova è online ──────────────────────────────────────────
-- «Resta o via» non si chiede e non si mostra più, ma nelle schede di prima è ancora leggibile da fuori. Questa riga lo chiude.
-- Non prima: la pagina di adesso legge ancora quella colonna, e senza permesso non mostrerebbe più nessuno.
--   revoke select (stato) on public.persone from anon, authenticated;
