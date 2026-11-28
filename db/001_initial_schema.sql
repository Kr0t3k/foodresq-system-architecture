-- ============================================================================
-- FoodResq B2B — Schema initiala
-- ----------------------------------------------------------------------------
-- Marketplace dual: Donatii gratuite (catre voluntari) + Vanzari la reducere
-- (catre clienti, plata cash la livrare).
--
-- Conventii:
--   - UUID v4 pentru chei primare (gen_random_uuid())
--   - timestamptz pentru timpuri (UTC stocat)
--   - Coordonate: latitude + longitude ca NUMERIC (ORM-friendly)
--     plus geography(POINT, 4326) ca shadow pentru queries PostGIS
--   - snake_case pentru tabele si coloane
--   - constraint-uri CHECK explicite pentru enum-uri
--
-- DECIZII EXPLICITE:
--   - NU folosim triggere de DB. Toata logica de business sta in Backend,
--     in tranzactii atomice (BEGIN ... SELECT FOR UPDATE ... COMMIT).
--   - Plati: NU integram gateway de plati. Sistemul tine doar evidenta
--     tranzactiilor (rezervare + finalizare). Plata cash la livrare,
--     intre donator si beneficiar, in afara sistemului.
--   - Administrator: fara UI in MVP. Operatiile administrative (validare
--     conturi, gestionare categorii) se executa direct in DB sau prin
--     scripturi de service.
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto";
CREATE EXTENSION IF NOT EXISTS "postgis";

-- ============================================================================
-- TABELE
-- ============================================================================

CREATE TABLE product_category (
    id                       UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    nume                     VARCHAR(60) NOT NULL UNIQUE,
    tip                      VARCHAR(30) NOT NULL,
    shelf_life_default_zile  INTEGER     NOT NULL DEFAULT 7,

    CONSTRAINT chk_category_tip CHECK (
        tip IN ('perisabil', 'neperisabil', 'medicament', 'echipament')
    ),
    CONSTRAINT chk_category_shelf_life CHECK (shelf_life_default_zile > 0)
);

CREATE INDEX idx_category_tip ON product_category (tip);

COMMENT ON TABLE  product_category IS 'Categorii fixe — administrate prin scripturi, nu prin UI.';

-- ----- APP_USER -----
-- Toti utilizatorii. Diferentiati prin rol.

CREATE TABLE app_user (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email           VARCHAR(255) NOT NULL UNIQUE,
    parola_hash     VARCHAR(255) NOT NULL,
    nume            VARCHAR(100) NOT NULL,
    rol             VARCHAR(20)  NOT NULL,
    tip_donator     VARCHAR(10),                            -- juridic | fizic | NULL
    skills          JSONB        NOT NULL DEFAULT '[]'::jsonb,
    adresa          VARCHAR(300),
    latitude        NUMERIC(9, 6),
    longitude       NUMERIC(9, 6),
    locatie_gps     GEOGRAPHY(POINT, 4326),
    locatie_fixa    BOOLEAN      NOT NULL DEFAULT FALSE,
    status_validat  BOOLEAN      NOT NULL DEFAULT FALSE,
    creat_la        TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    actualizat_la   TIMESTAMPTZ  NOT NULL DEFAULT NOW(),

    CONSTRAINT chk_user_rol CHECK (
        rol IN ('vanzator_donator', 'client', 'voluntar', 'administrator')
    ),
    CONSTRAINT chk_user_tip_donator CHECK (
        tip_donator IS NULL OR tip_donator IN ('juridic', 'fizic')
    ),
    CONSTRAINT chk_user_tip_donator_required CHECK (
        rol <> 'vanzator_donator' OR tip_donator IS NOT NULL
    ),
    CONSTRAINT chk_user_lat CHECK (latitude  IS NULL OR latitude  BETWEEN -90  AND 90),
    CONSTRAINT chk_user_lng CHECK (longitude IS NULL OR longitude BETWEEN -180 AND 180)
);

CREATE INDEX idx_user_locatie_gps ON app_user USING GIST (locatie_gps);
CREATE INDEX idx_user_rol         ON app_user (rol) WHERE status_validat = TRUE;
CREATE INDEX idx_user_email       ON app_user (email);

COMMENT ON COLUMN app_user.rol IS
    'vanzator_donator (juridic sau fizic), client (cumparator), voluntar (preia donatii), administrator (fara UI in MVP).';
COMMENT ON COLUMN app_user.tip_donator IS
    'Doar pentru rol=vanzator_donator: juridic (retailer / supermarket) sau fizic (persoana individuala).';
COMMENT ON COLUMN app_user.locatie_fixa IS
    'TRUE pentru sediu fix; FALSE pentru entitati mobile (voluntari, food trucks).';

-- ----- LISTING -----
-- Anunt postat de un vanzator/donator. Poate fi donatie (gratis) sau vanzare (cu pret).

CREATE TABLE listing (
    id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    category_id           UUID NOT NULL REFERENCES product_category(id) ON DELETE RESTRICT,
    donator_id            UUID NOT NULL REFERENCES app_user(id)         ON DELETE CASCADE,
    tip_anunt             VARCHAR(10) NOT NULL,                          -- donatie | vanzare
    pret_unitar           NUMERIC(10, 2),                                -- NULL pentru donatie
    moneda                VARCHAR(3),                                    -- 'RON' pentru vanzare
    cantitate             NUMERIC(12, 3) NOT NULL,
    cantitate_disponibila NUMERIC(12, 3) NOT NULL,
    unitate_masura        VARCHAR(10) NOT NULL,
    descriere             VARCHAR(500),
    latitude              NUMERIC(9, 6) NOT NULL,
    longitude             NUMERIC(9, 6) NOT NULL,
    locatie_gps           GEOGRAPHY(POINT, 4326) NOT NULL,
    termen_expirare       DATE,
    valabil_pana_la       TIMESTAMPTZ NOT NULL,
    status                VARCHAR(20) NOT NULL DEFAULT 'disponibil',
    creat_la              TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT chk_listing_tip CHECK (tip_anunt IN ('donatie', 'vanzare')),
    CONSTRAINT chk_listing_pret CHECK (
        (tip_anunt = 'donatie' AND pret_unitar IS NULL AND moneda IS NULL) OR
        (tip_anunt = 'vanzare' AND pret_unitar IS NOT NULL AND pret_unitar > 0 AND moneda = 'RON')
    ),
    CONSTRAINT chk_listing_unitate CHECK (
        unitate_masura IN ('kg', 'l', 'buc', 'cutie')
    ),
    CONSTRAINT chk_listing_status CHECK (
        status IN ('disponibil', 'rezervat', 'epuizat', 'expirat', 'retras')
    ),
    CONSTRAINT chk_listing_cantitate         CHECK (cantitate > 0),
    CONSTRAINT chk_listing_cantitate_disp    CHECK (cantitate_disponibila BETWEEN 0 AND cantitate),
    CONSTRAINT chk_listing_lat CHECK (latitude  BETWEEN -90  AND 90),
    CONSTRAINT chk_listing_lng CHECK (longitude BETWEEN -180 AND 180)
);

CREATE INDEX idx_listing_locatie_gps  ON listing USING GIST (locatie_gps);
CREATE INDEX idx_listing_category     ON listing (category_id);
CREATE INDEX idx_listing_donator      ON listing (donator_id);
CREATE INDEX idx_listing_tip_anunt    ON listing (tip_anunt) WHERE status = 'disponibil';
CREATE INDEX idx_listing_disponibil   ON listing (status) WHERE status = 'disponibil';
CREATE INDEX idx_listing_valabil      ON listing (valabil_pana_la) WHERE status = 'disponibil';

COMMENT ON COLUMN listing.tip_anunt IS 'donatie (gratis, catre voluntari/ONG) sau vanzare (cu pret, catre clienti).';
COMMENT ON COLUMN listing.cantitate_disponibila IS 'Mentinuta in Backend prin tranzactii explicite (NU prin trigger).';
COMMENT ON COLUMN listing.status IS
    'Tranzitii: disponibil → rezervat (cantitate alocata partial) → epuizat (toata cantitatea consumata).
     disponibil → expirat (valabil_pana_la trecut, marcat de job batch).
     disponibil → retras (donatorul anuleaza).';

-- ----- TRANSACTION -----
-- Rezervare/preluare/cumparare a unei cantitati dintr-un listing.

CREATE TABLE transaction (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    listing_id      UUID NOT NULL REFERENCES listing(id)  ON DELETE RESTRICT,
    beneficiar_id   UUID NOT NULL REFERENCES app_user(id) ON DELETE CASCADE,
    cantitate       NUMERIC(12, 3) NOT NULL,
    suma_totala     NUMERIC(10, 2),                         -- NULL pentru donatii
    metoda_plata    VARCHAR(20) NOT NULL,                   -- gratuit | cash_on_delivery
    status          VARCHAR(20) NOT NULL DEFAULT 'rezervat',
    rezervat_la     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    finalizat_la    TIMESTAMPTZ,
    anulat_la       TIMESTAMPTZ,

    CONSTRAINT chk_transaction_status CHECK (
        status IN ('rezervat', 'finalizat', 'anulat')
    ),
    CONSTRAINT chk_transaction_metoda CHECK (
        metoda_plata IN ('gratuit', 'cash_on_delivery')
    ),
    CONSTRAINT chk_transaction_cantitate CHECK (cantitate > 0),
    CONSTRAINT chk_transaction_suma CHECK (
        (metoda_plata = 'gratuit' AND suma_totala IS NULL) OR
        (metoda_plata = 'cash_on_delivery' AND suma_totala IS NOT NULL AND suma_totala > 0)
    )
);

CREATE INDEX idx_transaction_listing     ON transaction (listing_id);
CREATE INDEX idx_transaction_beneficiar  ON transaction (beneficiar_id);
CREATE INDEX idx_transaction_status      ON transaction (status) WHERE status = 'rezervat';

COMMENT ON TABLE transaction IS
    'Evidenta tranzactiilor: voluntar preia donatie (metoda=gratuit) sau client cumpara cu cash on delivery.';
COMMENT ON COLUMN transaction.status IS
    'rezervat (initial), finalizat (preluat fizic + plata daca e cazul), anulat (beneficiar/donator anuleaza).';

-- ============================================================================
-- LOGICA DE BUSINESS — RAMANE IN BACKEND, NU IN DB
-- ============================================================================
--
-- Reguli de mentinere `cantitate_disponibila` si `listing.status`:
--
-- 1. La crearea unei tranzactii (status='rezervat'):
--      BEGIN;
--        SELECT cantitate_disponibila FROM listing WHERE id=X FOR UPDATE;
--        -- verificare: cantitate <= cantitate_disponibila
--        INSERT INTO transaction (status='rezervat', ...);
--        UPDATE listing SET cantitate_disponibila = cantitate_disponibila - cantitate;
--        IF cantitate_disponibila == 0 THEN
--           UPDATE listing SET status = 'epuizat';
--        ELSIF cantitate_disponibila < cantitate_initiala THEN
--           UPDATE listing SET status = 'rezervat';  -- partial alocat
--        END IF;
--      COMMIT;
--
-- 2. La schimbare 'rezervat' -> 'anulat':
--      BEGIN;
--        UPDATE transaction SET status='anulat', anulat_la=NOW();
--        UPDATE listing SET cantitate_disponibila = cantitate_disponibila + cantitate;
--        UPDATE listing SET status = 'disponibil' WHERE cantitate_disponibila > 0;
--      COMMIT;
--
-- 3. La schimbare 'rezervat' -> 'finalizat':
--      UPDATE transaction SET status='finalizat', finalizat_la=NOW();
--      (nicio modificare la listing; cantitatea ramane consumata permanent)
--
-- 4. Job batch (cron, la fiecare ora):
--      UPDATE listing SET status = 'expirat'
--       WHERE status IN ('disponibil', 'rezervat')
--         AND valabil_pana_la < NOW();
-- ============================================================================

-- ============================================================================
-- SEED — date initiale
-- ============================================================================

INSERT INTO product_category (id, nume, tip, shelf_life_default_zile) VALUES
    ('00000000-0000-0000-0000-000000000001', 'legume',           'perisabil',       5),
    ('00000000-0000-0000-0000-000000000002', 'fructe',           'perisabil',       5),
    ('00000000-0000-0000-0000-000000000003', 'lactate',          'perisabil',       3),
    ('00000000-0000-0000-0000-000000000004', 'panificatie',      'perisabil',       2),
    ('00000000-0000-0000-0000-000000000005', 'mezeluri',         'perisabil',       4),
    ('00000000-0000-0000-0000-000000000006', 'conserve',         'neperisabil',   730),
    ('00000000-0000-0000-0000-000000000007', 'paste_orez',       'neperisabil',   365),
    ('00000000-0000-0000-0000-000000000008', 'bauturi',          'neperisabil',   180),
    ('00000000-0000-0000-0000-000000000009', 'mancare_gatita',   'perisabil',       1),
    ('00000000-0000-0000-0000-00000000000a', 'medicamente_otc',  'medicament',    365),
    ('00000000-0000-0000-0000-00000000000b', 'echipament_med',   'echipament',    365);

INSERT INTO app_user (id, email, parola_hash, nume, rol, tip_donator, skills,
                      adresa, latitude, longitude, locatie_gps, locatie_fixa, status_validat) VALUES
    -- Voluntari (mobili)
    ('11111111-1111-1111-1111-111111111111',
     'ana.voluntar@example.com',
     '$2b$12$LQ3HJzKHj5VYqYQwT3Z5ueXf5KxqLmMqQ8KLWv3qzqzqzqzqzqzqu',
     'Ana Popescu', 'voluntar', NULL, '["prim_ajutor","transport"]'::jsonb,
     NULL, 44.426800, 26.102500,
     ST_SetSRID(ST_MakePoint(26.102500, 44.426800), 4326)::geography,
     FALSE, TRUE),

    ('22222222-2222-2222-2222-222222222222',
     'mihai.voluntar@example.com',
     '$2b$12$LQ3HJzKHj5VYqYQwT3Z5ueXf5KxqLmMqQ8KLWv3qzqzqzqzqzqzqu',
     'Mihai Ionescu', 'voluntar', NULL, '["transport","logistica"]'::jsonb,
     NULL, 44.435000, 26.110000,
     ST_SetSRID(ST_MakePoint(26.110000, 44.435000), 4326)::geography,
     FALSE, TRUE),

    -- Vanzator/Donator persoana juridica (Retailer demo)
    ('33333333-3333-3333-3333-333333333333',
     'retailer.partner@example.com',
     '$2b$12$LQ3HJzKHj5VYqYQwT3Z5ueXf5KxqLmMqQ8KLWv3qzqzqzqzqzqzqu',
     'FreshMarket Retail Partner', 'vanzator_donator', 'juridic', '[]'::jsonb,
     'Splaiul Independentei 210-210B, Bucuresti', 44.437800, 26.068300,
     ST_SetSRID(ST_MakePoint(26.068300, 44.437800), 4326)::geography,
     TRUE, TRUE),

    -- Vanzator/Donator persoana fizica
    ('55555555-5555-5555-5555-555555555555',
     'ion.donator@example.com',
     '$2b$12$LQ3HJzKHj5VYqYQwT3Z5ueXf5KxqLmMqQ8KLWv3qzqzqzqzqzqzqu',
     'Ion Stancu', 'vanzator_donator', 'fizic', '[]'::jsonb,
     'Strada Lipscani 12, Bucuresti', 44.431900, 26.103200,
     ST_SetSRID(ST_MakePoint(26.103200, 44.431900), 4326)::geography,
     TRUE, TRUE),

    -- Client/Cumparator
    ('66666666-6666-6666-6666-666666666666',
     'maria.client@example.com',
     '$2b$12$LQ3HJzKHj5VYqYQwT3Z5ueXf5KxqLmMqQ8KLWv3qzqzqzqzqzqzqu',
     'Maria Diaconu', 'client', NULL, '[]'::jsonb,
     'Bulevardul Unirii 50, Bucuresti', 44.427500, 26.100000,
     ST_SetSRID(ST_MakePoint(26.100000, 44.427500), 4326)::geography,
     TRUE, TRUE),

    -- Administrator (fara UI, dar are cont in DB pentru audit)
    ('44444444-4444-4444-4444-444444444444',
     'admin@foodresq.example',
     '$2b$12$LQ3HJzKHj5VYqYQwT3Z5ueXf5KxqLmMqQ8KLWv3qzqzqzqzqzqzqu',
     'Admin Platforma', 'administrator', NULL, '[]'::jsonb,
     NULL, NULL, NULL, NULL,
     TRUE, TRUE);

-- ----- Listings -----

INSERT INTO listing (id, category_id, donator_id, tip_anunt, pret_unitar, moneda,
                     cantitate, cantitate_disponibila,
                     unitate_masura, descriere, latitude, longitude, locatie_gps,
                     termen_expirare, valabil_pana_la, status) VALUES
    -- Donatie de la retailer: 100kg legume gratis
    ('dddddddd-dddd-dddd-dddd-dddddddddddd',
     '00000000-0000-0000-0000-000000000001',
     '33333333-3333-3333-3333-333333333333',
     'donatie', NULL, NULL,
     100.0, 100.0,
     'kg', 'Lot legume mixt — varza, morcovi, cartofi',
     44.437800, 26.068300,
     ST_SetSRID(ST_MakePoint(26.068300, 44.437800), 4326)::geography,
     CURRENT_DATE + INTERVAL '3 days',
     NOW() + INTERVAL '3 days',
     'disponibil'),

    -- Vanzare de la retailer: 200l lapte la 4 RON/litru (50% reducere)
    ('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee',
     '00000000-0000-0000-0000-000000000003',
     '33333333-3333-3333-3333-333333333333',
     'vanzare', 4.00, 'RON',
     200.0, 200.0,
     'l', 'Lapte 1.5% expira maine — pret redus 50%',
     44.437800, 26.068300,
     ST_SetSRID(ST_MakePoint(26.068300, 44.437800), 4326)::geography,
     CURRENT_DATE + INTERVAL '1 day',
     NOW() + INTERVAL '24 hours',
     'disponibil'),

    -- Vanzare de la retailer: 500 cutii conserve la 5 RON/cutie
    ('ffffffff-ffff-ffff-ffff-ffffffffffff',
     '00000000-0000-0000-0000-000000000006',
     '33333333-3333-3333-3333-333333333333',
     'vanzare', 5.00, 'RON',
     500.0, 500.0,
     'cutie', 'Conserve fasole boabe — surplus stoc',
     44.437800, 26.068300,
     ST_SetSRID(ST_MakePoint(26.068300, 44.437800), 4326)::geography,
     CURRENT_DATE + INTERVAL '180 days',
     NOW() + INTERVAL '30 days',
     'disponibil'),

    -- Donatie de la persoana fizica: 2kg cartofi gratis
    ('99999999-9999-9999-9999-999999999999',
     '00000000-0000-0000-0000-000000000001',
     '55555555-5555-5555-5555-555555555555',
     'donatie', NULL, NULL,
     2.0, 2.0,
     'kg', 'Cartofi din gospodarie — surplus de la vacanta',
     44.431900, 26.103200,
     ST_SetSRID(ST_MakePoint(26.103200, 44.431900), 4326)::geography,
     CURRENT_DATE + INTERVAL '5 days',
     NOW() + INTERVAL '5 days',
     'disponibil');

-- ============================================================================
-- VERIFICARI (rulati manual dupa primul deploy)
-- ============================================================================
-- 1. Numaratoare:
--   SELECT 'product_category' AS t, COUNT(*) FROM product_category
--   UNION ALL SELECT 'app_user', COUNT(*) FROM app_user
--   UNION ALL SELECT 'listing',  COUNT(*) FROM listing
--   UNION ALL SELECT 'transaction', COUNT(*) FROM transaction;
--
-- 2. Listings disponibile pe tip:
--   SELECT tip_anunt, COUNT(*), SUM(cantitate_disponibila) FROM listing
--    WHERE status = 'disponibil' GROUP BY tip_anunt;
--
-- 3. Voluntari intr-o raza de 5km (matching donatii):
--   SELECT id, nume,
--          ST_Distance(locatie_gps, ST_GeogFromText('SRID=4326;POINT(26.1025 44.4268)')) / 1000 AS km
--     FROM app_user
--    WHERE rol = 'voluntar' AND status_validat = TRUE
--      AND ST_DWithin(locatie_gps, ST_GeogFromText('SRID=4326;POINT(26.1025 44.4268)'), 5000)
--    ORDER BY km;
-- ============================================================================
