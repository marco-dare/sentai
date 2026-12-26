-- Sentài · immagini caricate dalla pagina carica.html
-- Da eseguire una volta nel progetto Supabase (SQL Editor), dopo schema.sql. Si può rilanciare: non cancella niente.
-- Non è mai stato provato su un progetto vero: appena lanciato va fatta la prova scritta in fondo.
--
-- Come funziona
--   1. Chi carica sceglie un'immagine. La pagina la rimpicciolisce e la rifà come JPEG prima di mandarla: pesa poco,
--      e spariscono i dati nascosti nelle foto del telefono (luogo e ora dello scatto, modello del telefono).
--   2. Il file va nel cassetto privato `caricamenti` (Storage). Il nome del file è a caso, non dice di chi è.
--   3. Subito dopo la pagina scrive una riga nella tabella `caricamenti`: nome, cognome, descrizione, nome del file.
--   4. La riga nasce con approvata = false. Per ora approvata non accende niente: di pubblico non c'è nulla.
--      Serve a te per segnare quelle guardate, ed è già pronta se un giorno le immagini andranno mostrate (vedi in fondo).
--
-- Chi può fare cosa
--   · chiunque apra la pagina: aggiungere un file e aggiungere una riga. Nient'altro: non legge, non elenca,
--     non scarica, non sostituisce e non cancella. Nemmeno la propria immagine, una volta mandata.
--   · tu, dal pannello di Supabase: tutto. Le immagini si guardano in Storage → caricamenti, le righe in Table Editor.
--
-- I freni, perché un modulo aperto a tutti prima o poi qualcuno lo prende di mira
--   · il cassetto accetta solo JPEG fino a 3 MB: lo controlla Supabase, non solo la pagina
--   · i nomi dei file devono avere la forma che dà la pagina, così non si può scrivere dove si vuole
--   · si entra da una porta sola, il caricamento normale che fa la pagina. Le altre strade che Storage offre
--     (gli indirizzi di caricamento firmati, i caricamenti a pezzi) restano chiuse: da lì il tetto si potrebbe aggirare
--   · un tetto ai file: 300 in tutto e 120 in un'ora. Arrivati lì i caricamenti si fermano da soli
--     (300 file da 3 MB stanno sotto il giga del piano gratuito). I numeri si cambiano nella funzione qui sotto
--   · una riga si può scrivere solo se il suo file è arrivato davvero, e una volta sola per file
--   · il tipo del file è quello dichiarato da chi lo manda, Supabase non lo apre per controllare: anche per questo
--     niente diventa pubblico senza che qualcuno l'abbia guardato

-- ── il cassetto ──────────────────────────────────────────────────────────────
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('caricamenti', 'caricamenti', false, 3145728, array['image/jpeg'])
on conflict (id) do update
  set public = false,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- ── aperto o chiuso ──────────────────────────────────────────────────────────
-- Risponde «sì, si può ancora caricare». Qui stanno la scadenza e i tetti.
-- Lo chiede anche la pagina quando si apre: se la risposta è no mostra «I caricamenti sono fermi per ora» al posto del modulo.
-- Il tetto di un'ora (120) è un freno contro chi ne manda a raffica: se all'incontro vi aspettate più di cento immagini
-- nella stessa ora, alzatelo prima, altrimenti il modulo si ferma da solo finché l'ora non è passata.
-- La scadenza è la mezzanotte dopo l'incontro di domenica 27 dicembre 2026: si carica per tutto il 27, dal 28 non più.
-- Per cambiarla: scrivi un'altra data al posto di '2026-12-28 00:00 Europe/Rome' e rilancia questo blocco
-- ('infinity' vuol dire nessuna scadenza).
-- La stessa data va messa in carica.html (CHIUDE, lì si scrive l'ultimo giorno utile: 2026-12-27), così la pagina lo dice
-- prima che uno compili il modulo.
-- Per chiudere subito: scrivi una data passata.
create or replace function public.caricamenti_aperti()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select now() < '2026-12-28 00:00 Europe/Rome'::timestamptz
     and (select count(*) from storage.objects o
           where o.bucket_id = 'caricamenti') < 300
     and (select count(*) from storage.objects o
           where o.bucket_id = 'caricamenti' and o.created_at > now() - interval '1 hour') < 120;
$$;

revoke all on function public.caricamenti_aperti() from public;
grant execute on function public.caricamenti_aperti() to anon, authenticated;

-- chi visita può solo aggiungere un file, solo in questo cassetto, solo con un nome fatto così: 8-4-4-4-12 caratteri e .jpg
-- Non ci sono regole per leggere, cambiare o cancellare: senza regola, Supabase lo vieta.
--
-- La riga con allow_only_operation dice «solo il caricamento normale». Senza, lo stesso permesso lascerebbe anche
-- chiedere a Storage un indirizzo di caricamento firmato: lì scadenza e tetti vengono guardati quando l'indirizzo
-- nasce, non quando viene usato, e l'indirizzo vale due ore. Uno ne chiede mille finché il conto è basso e poi
-- carica mille file. Così invece ogni file che entra passa da qui, uno alla volta.
drop policy if exists "caricamenti · chiunque aggiunge una immagine" on storage.objects;
create policy "caricamenti · chiunque aggiunge una immagine"
  on storage.objects for insert
  to anon, authenticated
  with check (
    bucket_id = 'caricamenti'
    and name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
    and storage.allow_only_operation('storage.object.upload')
    and public.caricamenti_aperti()
  );

-- ── la tabella ───────────────────────────────────────────────────────────────
create table if not exists public.caricamenti (
  id uuid primary key default gen_random_uuid(),
  n bigint generated always as identity unique,           -- ordine di arrivo
  nome text not null check (char_length(btrim(nome)) between 2 and 40),
  cognome text not null check (char_length(btrim(cognome)) between 2 and 40),
  descrizione text not null default '' check (char_length(descrizione) <= 280),
  file text not null unique                               -- il nome del file dentro il cassetto
    check (file ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'),
  larghezza integer check (larghezza between 1 and 10000), -- in pixel, come le dichiara la pagina
  altezza integer check (altezza between 1 and 10000),
  consenso timestamptz not null default now(),            -- quando ha messo le spunte e mandato: l'ora la segna il database
  informativa text not null default '' check (char_length(informativa) <= 20), -- la versione dell'informativa che ha letto
  approvata boolean not null default false,               -- la metti a true tu
  creata timestamptz not null default now()
);

comment on table public.caricamenti is 'Le immagini mandate dalla pagina carica.html. Una riga per immagine; il file sta in Storage, cassetto caricamenti.';
comment on column public.caricamenti.file is 'Nome del file in Storage → caricamenti';
comment on column public.caricamenti.approvata is 'true = guardata e approvata da Sentài. Per ora non rende pubblico niente';

-- una riga entra solo se il suo file è arrivato davvero nel cassetto
create or replace function public.caricamenti_controllo()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1 from storage.objects o
     where o.bucket_id = 'caricamenti' and o.name = new.file
  ) then
    raise exception 'Il file % non è nel cassetto caricamenti', new.file using errcode = '23514';
  end if;
  new.nome := btrim(new.nome);
  new.cognome := btrim(new.cognome);
  new.descrizione := btrim(new.descrizione);
  return new;
end;
$$;

-- lo usa solo la tabella, qui sotto: da fuori non si chiama
revoke execute on function public.caricamenti_controllo() from public, anon, authenticated;

drop trigger if exists caricamenti_controllo on public.caricamenti;
create trigger caricamenti_controllo
  before insert on public.caricamenti
  for each row execute function public.caricamenti_controllo();

-- permessi: prima si toglie tutto, poi si concede colonna per colonna.
-- Chi visita scrive solo queste sette colonne: consenso, approvata e creata le decide il database.
alter table public.caricamenti enable row level security;

revoke all on public.caricamenti from anon, authenticated;

grant insert (nome, cognome, descrizione, file, larghezza, altezza, informativa)
  on public.caricamenti to anon, authenticated;

-- qui la regola lascia passare tutti: a fare da filtro sono il controllo qui sopra (il file deve esserci, e ha già
-- passato scadenza e tetti quando è entrato nel cassetto) e il fatto che ogni file vale per una riga sola.
-- Non si richiama caricamenti_aperti() apposta: altrimenti l'ultima immagine ammessa dal tetto resterebbe senza riga.
drop policy if exists "chiunque aggiunge un caricamento" on public.caricamenti;
create policy "chiunque aggiunge un caricamento"
  on public.caricamenti for insert
  to anon, authenticated
  with check (true);

-- nessuna regola per leggere, modificare o cancellare: da fuori la tabella è un pozzo, ci si può solo mettere.

-- ── per lavorarci dal pannello ───────────────────────────────────────────────
-- Gli arrivi, dal più recente. Il file si apre da Storage → caricamenti, cercando il nome.
--   select n, nome, cognome, descrizione, file, creata, approvata from public.caricamenti order by n desc;
--
-- File arrivati senza riga (qualcuno ha mandato l'immagine e poi il modulo non è passato, oppure sono prove o abusi):
--   select o.name, o.created_at from storage.objects o
--     left join public.caricamenti c on c.file = o.name
--    where o.bucket_id = 'caricamenti' and c.id is null order by o.created_at;
--
-- Cosa ha accettato chi manda (le tre spunte di carica.html e l'informativa): l'immagine viene mostrata durante l'incontro,
-- proiettata o stampata, con nome e descrizione. Non va online, e va cancellata ENTRO TRENTA GIORNI DALL'INCONTRO,
-- file e riga. L'incontro è il 27 dicembre 2026, quindi ENTRO IL 26 GENNAIO 2027. Segnati la data: non c'è una pulizia automatica.
--
-- Togliere un'immagine, quando la persona lo chiede o a fine attività: prima il file da Storage → caricamenti
-- (dal pannello, col cestino), poi la riga dal Table Editor. I file NON vanno cancellati con una query:
-- sparirebbe solo la voce nell'elenco e il file resterebbe sul disco, senza più modo di trovarlo.

-- ── prova, appena lanciato questo file ───────────────────────────────────────
--   1. Apri localhost:4173/carica.html?pub (in carica.html SB deve avere l'indirizzo del progetto e la chiave pubblica)
--      e manda un'immagine. Deve comparire «Ricevuto». Poi la stessa prova da un telefono.
--   2. Nel pannello: una riga nuova in caricamenti con approvata = false, e il file in Storage → caricamenti.
--   3. Da fuori non si deve leggere niente. Nel terminale, con l'indirizzo e la chiave pubblica al posto dei segnaposto
--      e il nome del file appena arrivato:
--        curl -i "https://PROGETTO.supabase.co/rest/v1/caricamenti?select=*" -H "apikey: CHIAVE_PUBBLICA"
--        curl -i "https://PROGETTO.supabase.co/storage/v1/object/caricamenti/NOME-DEL-FILE.jpg" -H "apikey: CHIAVE_PUBBLICA"
--      Tutte e due devono rispondere con un errore (permesso negato, oppure non trovato), mai con i dati o con l'immagine.
--   4. La porta di servizio deve essere chiusa. Chiedere un indirizzo di caricamento firmato deve dare errore
--      (il nome è inventato apposta, basta che abbia la forma giusta):
--        curl -i -X POST "https://PROGETTO.supabase.co/storage/v1/object/upload/sign/caricamenti/00000000-0000-4000-8000-000000000000.jpg" -H "apikey: CHIAVE_PUBBLICA"
--      Se risponde con un indirizzo (una riga con dentro «token»), la regola del cassetto non sta facendo il suo lavoro: non aprire.
--   5. Chiuso vuol dire chiuso. Rilancia il blocco «aperto o chiuso» con una data passata al posto di quella vera,
--      ricarica la pagina: al posto del modulo deve comparire «I caricamenti sono fermi per ora». Poi rimetti la data vera.
--   6. Cancella la prova: file dal pannello Storage, riga dal Table Editor.

-- ── SE UN GIORNO LE IMMAGINI VANNO MOSTRATE SUL SITO ─────────────────────────
-- Da NON lanciare adesso. Prima servono: la decisione, il consenso scritto per la pubblicazione nel modulo
-- e l'informativa aggiornata. Chi ha già mandato un'immagine ha detto sì solo a mostrarla all'incontro:
-- le sue immagini non si possono pubblicare senza chiederglielo di nuovo.
-- Poi si tolgono i trattini qui sotto e si lancia solo questo blocco.
-- Da quel momento chiunque legge le righe approvate (non le altre) e scarica solo le immagini approvate.
--
-- grant select (n, nome, cognome, descrizione, file, larghezza, altezza, creata)
--   on public.caricamenti to anon, authenticated;
--
-- create policy "chiunque legge i caricamenti approvati"
--   on public.caricamenti for select
--   to anon, authenticated
--   using (approvata);
--
-- create or replace function public.caricamento_approvato(nome_file text)
-- returns boolean
-- language sql
-- stable
-- security definer
-- set search_path = ''
-- as $$
--   select exists (select 1 from public.caricamenti c where c.file = nome_file and c.approvata);
-- $$;
-- revoke all on function public.caricamento_approvato(text) from public;
-- grant execute on function public.caricamento_approvato(text) to anon, authenticated;
--
-- create policy "caricamenti · chiunque vede le immagini approvate"
--   on storage.objects for select
--   to anon, authenticated
--   using (bucket_id = 'caricamenti' and public.caricamento_approvato(name));
