-- Sentài · il conteggio anonimo delle visite
-- Da eseguire una volta nel progetto Supabase (SQL Editor). Si può rilanciare.
-- Sta in un file suo perché schema.sql non si può più rilanciare (vedi le prime righe di quel file).
--
-- Che cosa si conta
--   Ogni volta che chi visita cambia sezione la pagina manda una riga: quale sezione, da quale arriva, se usa un telefono
--   o un computer e, solo alla prima riga della visita, il dominio del sito da cui è arrivato. In più una riga la prima
--   volta che usa la ricerca. Non parte quale scheda è stata aperta né che cosa è stato cercato.
--   Ogni visita ha un codice a caso che vive nella memoria della pagina: niente cookie, niente salvato nel dispositivo,
--   e alla visita dopo è un altro. Non si salvano indirizzo IP, browser, né un legame con la scheda di chi è in archivio.
--   L'ora la mette il database, arrotondata all'ora piena: così una riga non si può accostare, minuto per minuto,
--   ai registri tecnici dei fornitori.
--
-- Chi legge cosa
--   · chiunque: niente. Da fuori si può solo aggiungere una riga, e solo attraverso registra_evento, che accetta
--     sezioni e azioni di un elenco fisso
--   · chi ha fatto l'accesso ma non amministra: niente, la lettura torna vuota
--   · chi amministra (tabella amministratori): i numeri, dalla pagina #statistiche del sito
--   I numeri non vanno mai in questo archivio, che è pubblico: né esportazioni, né schermate.

-- ── Chi amministra ──────────────────────────────────────────────────────────────────────────────────────────────
-- Una riga per ogni persona che può leggere le statistiche: il suo identificativo tra gli utenti di Supabase, non l'email.
-- Le stesse persone ricevono l'avviso di una scheda nuova, la leggono e la decidono dalla pagina di revisione (approvazione.sql).
-- Da fuori la tabella non si legge e non si scrive. Come si aggiunge una persona è scritto in fondo.
create table if not exists public.amministratori (
  utente uuid primary key references auth.users (id) on delete cascade,
  da timestamptz not null default now()
);
alter table public.amministratori enable row level security;   -- nessuna regola: da fuori non si legge e non si scrive
revoke all on public.amministratori from anon, authenticated;
comment on table public.amministratori is 'Chi cura l''archivio: legge le statistiche delle visite e decide le schede nuove. Solo identificativi, nessuna email';

-- risponde solo «sì» o «no», e solo di chi la chiama
create or replace function public.sono_amministratore()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.amministratori a where a.utente = (select auth.uid()));
$$;
revoke all on function public.sono_amministratore() from public, anon, authenticated;
grant execute on function public.sono_amministratore() to authenticated;


-- ── Gli eventi ──────────────────────────────────────────────────────────────────────────────────────────────────
create table if not exists public.eventi (
  id bigint generated always as identity primary key,
  quando timestamptz not null default date_trunc('hour', now()),   -- l'ora piena: minuti e secondi non si tengono
  visita uuid not null,                                            -- codice a caso della visita, scelto dalla pagina e mai salvato nel dispositivo
  azione text not null check (azione in ('vista', 'ricerca')),
  sezione text not null check (sezione in ('home', 'persone', 'mappa', 'info', 'privacy', 'scheda', 'aggiungiti', 'chat')),
  da text check (da in ('home', 'persone', 'mappa', 'info', 'privacy', 'scheda', 'aggiungiti', 'chat')),   -- la sezione di prima; vuota all'ingresso
  dispositivo text not null check (dispositivo in ('telefono', 'computer')),
  provenienza text check (provenienza ~ '^[a-z0-9.-]{1,60}$')      -- solo il dominio del sito da cui si arriva, e solo all'ingresso
);
create index if not exists eventi_quando on public.eventi (quando);
comment on table public.eventi is 'Conteggio anonimo delle visite: sezioni viste e passaggi da una all''altra. Nessun dato che dica chi è la persona';

alter table public.eventi enable row level security;
revoke all on public.eventi from anon, authenticated;
grant select on public.eventi to authenticated;

drop policy if exists "le statistiche le legge solo chi amministra" on public.eventi;
create policy "le statistiche le legge solo chi amministra"
  on public.eventi for select
  to authenticated
  using ((select public.sono_amministratore()));
-- nessuna regola per aggiungere, cambiare o cancellare da fuori: si aggiunge solo dalla funzione qui sotto


-- ── Aggiungere una riga ─────────────────────────────────────────────────────────────────────────────────────────
-- L'unica porta da fuori. Accetta solo i valori dell'elenco, e quello che non torna lo lascia cadere senza errori:
-- la pagina non deve mai fermarsi per il conteggio. Due freni: 1500 righe in un'ora e 300.000 in tutto, per tutti
-- insieme. Oltre, non si conta più finché non si scende: nessuno può riempire il database.
create or replace function public.registra_evento(
  visita uuid,
  azione text,
  sezione text,
  da text default null,
  dispositivo text default 'computer',
  provenienza text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  sez constant text[] := array['home', 'persone', 'mappa', 'info', 'privacy', 'scheda', 'aggiungiti', 'chat'];
  ora constant timestamptz := date_trunc('hour', now());
  prov text := registra_evento.provenienza;
begin
  if registra_evento.visita is null
     or registra_evento.azione is null or registra_evento.azione not in ('vista', 'ricerca')
     or registra_evento.sezione is null or not (registra_evento.sezione = any (sez))
     or (registra_evento.da is not null and not (registra_evento.da = any (sez)))
     or registra_evento.dispositivo is null or registra_evento.dispositivo not in ('telefono', 'computer') then
    return;
  end if;
  if prov is not null and prov !~ '^[a-z0-9.-]{1,60}$' then
    prov := null;
  end if;
  if (select count(*) from public.eventi e where e.quando = ora) >= 1500
     or (select c.reltuples from pg_catalog.pg_class c where c.oid = 'public.eventi'::regclass) >= 300000 then
    return;
  end if;
  insert into public.eventi (quando, visita, azione, sezione, da, dispositivo, provenienza)
  values (ora, registra_evento.visita, registra_evento.azione, registra_evento.sezione, registra_evento.da,
          registra_evento.dispositivo, prov);
end;
$$;
revoke all on function public.registra_evento(uuid, text, text, text, text, text) from public;
grant execute on function public.registra_evento(uuid, text, text, text, text, text) to anon, authenticated;


-- ── Leggere i numeri ────────────────────────────────────────────────────────────────────────────────────────────
-- La chiama la pagina #statistiche dopo l'accesso. Gira con i permessi di chi la chiama: se non amministra, la regola
-- della tabella non gli fa leggere niente, e la funzione glielo dice subito con un rifiuto.
-- I giorni sono quelli di Roma. Risponde gli ultimi `giorni` giorni, oggi compreso (da 1 a 366).
create or replace function public.statistiche(giorni integer default 30)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  v_n constant integer := least(greatest(coalesce(giorni, 30), 1), 366);
  v_oggi constant date := (now() at time zone 'Europe/Rome')::date;
  v_dal constant date := v_oggi - (v_n - 1);
  v_r jsonb;
begin
  if not public.sono_amministratore() then
    raise exception 'non autorizzato' using errcode = '42501';
  end if;
  with e as (
    select x.visita, x.azione, x.sezione, x.da, x.dispositivo, x.provenienza,
           (x.quando at time zone 'Europe/Rome')::date as g
      from public.eventi x
     where x.quando >= (v_dal::timestamp at time zone 'Europe/Rome')
  ), v as (
    select * from e where e.azione = 'vista'
  )
  select jsonb_build_object(
    'dal', v_dal,
    'al', v_oggi,
    'totali', (select jsonb_build_object(
        'visite', count(distinct e.visita),
        'viste', count(*) filter (where e.azione = 'vista'),
        'schede', count(*) filter (where e.azione = 'vista' and e.sezione = 'scheda'),
        'ricerche', count(*) filter (where e.azione = 'ricerca'),
        'aggiungiti', count(*) filter (where e.azione = 'vista' and e.sezione = 'aggiungiti')) from e),
    'giorni', (select jsonb_agg(jsonb_build_object('g', d.g, 'visite', coalesce(t.visite, 0), 'viste', coalesce(t.viste, 0)) order by d.g)
        from (select s::date as g from generate_series(v_dal::timestamp, v_oggi::timestamp, interval '1 day') s) d
        left join (select e.g, count(distinct e.visita) as visite, count(*) filter (where e.azione = 'vista') as viste from e group by e.g) t on t.g = d.g),
    'sezioni', (select coalesce(jsonb_agg(jsonb_build_object('s', t.s, 'n', t.n) order by t.n desc, t.s), '[]'::jsonb)
        from (select v.sezione as s, count(*) as n from v group by v.sezione) t),
    'percorsi', (select coalesce(jsonb_agg(jsonb_build_object('da', t.da, 'a', t.a, 'n', t.n) order by t.n desc, t.da, t.a), '[]'::jsonb)
        from (select v.da, v.sezione as a, count(*) as n from v where v.da is not null group by v.da, v.sezione order by count(*) desc, v.da, v.sezione limit 12) t),
    'dispositivi', (select coalesce(jsonb_agg(jsonb_build_object('d', t.d, 'n', t.n) order by t.n desc, t.d), '[]'::jsonb)
        from (select e.dispositivo as d, count(distinct e.visita) as n from e group by e.dispositivo) t),
    'provenienze', (select coalesce(jsonb_agg(jsonb_build_object('p', t.p, 'n', t.n) order by t.n desc, t.p), '[]'::jsonb)
        from (select coalesce(v.provenienza, 'diretta') as p, count(*) as n from v where v.da is null group by 1 order by count(*) desc, 1 limit 12) t)
  ) into v_r;
  return v_r;
end;
$$;
revoke all on function public.statistiche(integer) from public, anon;
grant execute on function public.statistiche(integer) to authenticated;


-- ── Pulizia ─────────────────────────────────────────────────────────────────────────────────────────────────────
-- Le righe più vecchie di dodici mesi si cancellano da sole, ogni notte (lo dice anche l'informativa).
create extension if not exists pg_cron;
select cron.schedule(
  'sentai-eventi',
  '45 4 * * *',
  $$delete from public.eventi where quando < now() - interval '12 months'$$
);


-- ══════════════ CHI AMMINISTRA: COME SI AGGIUNGE ══════════════
-- Serve un utente di Supabase con email e password. Le nuove registrazioni sono chiuse da un blocco nel database
-- (registrazioni-chiuse.sql): per creare l'utente il blocco si apre per un solo indirizzo e si richiude subito dopo.
-- INDIRIZZO è l'email di chi amministra: si scrive nel SQL Editor, mai in questo file.
--
--   1. Aprire il blocco per quell'indirizzo soltanto, e solo finché non ci sono altri utenti:
--        create or replace function public.registrazioni_chiuse() returns trigger language plpgsql set search_path = '' as $f$
--        begin
--          if lower(new.email) = 'INDIRIZZO' and not exists (select 1 from auth.users) then return new; end if;
--          raise exception 'Sentài: le nuove registrazioni con email sono chiuse. Vedi supabase/registrazioni-chiuse.sql' using errcode = '42501';
--        end; $f$;
--   2. Nel pannello di Supabase: Authentication → Users → Add user → Create new user. Email, una password lunga
--      scelta da chi amministra, «Auto Confirm User» acceso. La password la scrive lui, e non va in nessun file.
--   3. Richiudere il blocco: rilanciare registrazioni-chiuse.sql
--   4. Dargli la lettura:
--        insert into public.amministratori (utente) select id from auth.users where email = 'INDIRIZZO';
--
-- Togliere la lettura a qualcuno:
--   delete from public.amministratori where utente = (select id from auth.users where email = 'INDIRIZZO');
--
-- ══════════════ PER CONTROLLARE ══════════════
-- Da fuori (chiave pubblica) la tabella deve rispondere con un rifiuto, e statistiche pure:
--   curl "$URL/rest/v1/eventi?select=*" -H "apikey: $CHIAVE"                      → 401, permission denied
--   curl -X POST "$URL/rest/v1/rpc/statistiche" -H "apikey: $CHIAVE" -d '{}'       → 401
-- Come utente qualunque che ha fatto l'accesso, senza crearne uno (tutto viene annullato alla fine):
--   begin;
--   set local role authenticated;
--   select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000001","role":"authenticated"}', true);
--   select count(*) from public.eventi;        -- deve rispondere 0, anche se le righe ci sono
--   select public.statistiche(30);             -- deve rispondere «non autorizzato»
--   rollback;
--
-- ══════════════ PER SPEGNERE ══════════════
-- Smettere di contare senza toccare la pagina (le chiamate vengono rifiutate e la pagina non se ne accorge):
--   revoke execute on function public.registra_evento(uuid, text, text, text, text, text) from anon, authenticated;
-- Buttare via tutto quello che è stato contato:
--   truncate public.eventi;
