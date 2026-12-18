-- ============================================================================
-- InviteMe — Esquema Completo de Base de Datos (PostgreSQL 16 + PostGIS)
-- Basado en HLD_InviteMe.docx y InviteMe_Documento_base_del_proyecto.pdf
-- Arquitectura: 20 tablas normalizadas (12 entidades base §10 + 8 de soporte)
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto";
CREATE EXTENSION IF NOT EXISTS "postgis";

-- ============================================================================
-- 1. TIPOS ENUMERADOS (ENUMS)
-- ============================================================================

CREATE TYPE auth_provider_enum AS ENUM ('google', 'apple', 'phone');
CREATE TYPE event_status_enum AS ENUM ('borrador', 'publicado', 'en_vivo', 'cerrado');
CREATE TYPE guest_role_enum AS ENUM ('host', 'co_host', 'invitado');
CREATE TYPE rsvp_status_enum AS ENUM ('pendiente', 'asistire', 'quizas', 'no_asistire');
CREATE TYPE checkin_type_enum AS ENUM ('gps', 'toque', 'codigo', 'qr', 'aprobacion_host');
CREATE TYPE checkin_mode_enum AS ENUM ('gps_o_manual', 'toque', 'codigo', 'qr', 'aprobacion_host');
CREATE TYPE album_type_enum AS ENUM ('general', 'privado_host', 'moderado');
CREATE TYPE photo_status_enum AS ENUM ('pendiente', 'aprobada', 'rechazada', 'oculta');
CREATE TYPE challenge_type_enum AS ENUM (
    'quiz', 'votacion', 'mision_relampago', 'reto_foto', 'busqueda_objetos', 'bingo'
);
CREATE TYPE challenge_status_enum AS ENUM ('borrador', 'activo', 'finalizado');
CREATE TYPE entry_status_enum AS ENUM ('pendiente', 'aprobada', 'rechazada', 'anulada');
CREATE TYPE achievement_level_enum AS ENUM ('bronce', 'plata', 'oro', 'perfil');
CREATE TYPE reward_type_enum AS ENUM ('en_app', 'fisico', 'misterioso');
CREATE TYPE poi_type_enum AS ENUM ('parqueo', 'entrada', 'zona_fotos', 'otro');
CREATE TYPE music_provider_enum AS ENUM ('spotify', 'youtube_music');

-- ============================================================================
-- 2. MÓDULO DE IDENTIDAD Y NOTIFICACIONES
-- ============================================================================

CREATE TABLE users (
    id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    firebase_uid      VARCHAR(128) NOT NULL UNIQUE,
    auth_provider     auth_provider_enum NOT NULL,
    nombre            VARCHAR(100) NOT NULL,
    usuario           VARCHAR(40) NOT NULL UNIQUE,
    foto_url          TEXT,
    telefono          VARCHAR(25) UNIQUE,
    email             VARCHAR(150) UNIQUE,
    fecha_nacimiento  DATE, -- Edad mínima sugerida 16 años (§11.4)
    fcm_token         TEXT, -- Firebase Cloud Messaging (RF-17)
    activo            BOOLEAN NOT NULL DEFAULT TRUE,
    creado_en         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    actualizado_en    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_user_contact CHECK (email IS NOT NULL OR telefono IS NOT NULL)
);

CREATE TABLE events (
    id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    host_id               UUID NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    titulo                VARCHAR(120) NOT NULL,
    tipo                  VARCHAR(50) NOT NULL,
    descripcion           TEXT,
    codigo_vestimenta     VARCHAR(80),
    notas                 TEXT,
    inicio                TIMESTAMPTZ NOT NULL,
    fin                   TIMESTAMPTZ NOT NULL,
    direccion             VARCHAR(255) NOT NULL,
    referencia_lugar      VARCHAR(150),
    ubicacion             GEOGRAPHY(Point, 4326) NOT NULL, -- PostGIS
    radio_geocerca_m      INTEGER NOT NULL DEFAULT 100 CHECK (radio_geocerca_m BETWEEN 20 AND 2000),
    codigo_invitacion     VARCHAR(16) NOT NULL UNIQUE,
    codigo_checkin        CHAR(4) NOT NULL,
    retencion_album_dias  SMALLINT CHECK (retencion_album_dias IN (30, 90) OR retencion_album_dias IS NULL),
    estado                event_status_enum NOT NULL DEFAULT 'borrador',
    cerrado_en            TIMESTAMPTZ,
    creado_en             TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_event_dates CHECK (fin > inicio)
);

CREATE INDEX idx_events_ubicacion ON events USING GIST (ubicacion);
CREATE INDEX idx_events_host_estado ON events (host_id, estado);

CREATE TABLE notifications (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id     UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    event_id    UUID REFERENCES events(id) ON DELETE CASCADE,
    tipo        VARCHAR(40) NOT NULL, -- invitacion, recordatorio_7d, reto_activo, desbloqueo, premio
    titulo      VARCHAR(120) NOT NULL,
    cuerpo      TEXT NOT NULL,
    leida       BOOLEAN NOT NULL DEFAULT FALSE,
    enviado_en  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_notifications_user_unread ON notifications (user_id, leida, enviado_en DESC);

-- ============================================================================
-- 3. MÓDULO NÚCLEO DEL EVENTO, CONFIGURACIÓN Y DISEÑO (1:1 con events)
-- ============================================================================

CREATE TABLE event_settings (
    event_id                 UUID PRIMARY KEY REFERENCES events(id) ON DELETE CASCADE,
    chat_on                  BOOLEAN NOT NULL DEFAULT TRUE,
    chat_silenciado          BOOLEAN NOT NULL DEFAULT FALSE,
    album_tipo               album_type_enum NOT NULL DEFAULT 'moderado',
    juegos_on                BOOLEAN NOT NULL DEFAULT TRUE,
    ubicacion_on             BOOLEAN NOT NULL DEFAULT TRUE,
    premios_on               BOOLEAN NOT NULL DEFAULT TRUE,
    playlist_on              BOOLEAN NOT NULL DEFAULT FALSE,
    lista_visible            BOOLEAN NOT NULL DEFAULT TRUE,
    checkin_modo             checkin_mode_enum NOT NULL DEFAULT 'gps_o_manual',
    permitir_acompanantes    BOOLEAN NOT NULL DEFAULT TRUE,
    max_acompanantes         SMALLINT NOT NULL DEFAULT 2 CHECK (max_acompanantes BETWEEN 0 AND 10),
    invitados_pueden_invitar BOOLEAN NOT NULL DEFAULT FALSE,
    permitir_subida_galeria  BOOLEAN NOT NULL DEFAULT TRUE,
    max_fotos_por_invitado   SMALLINT NOT NULL DEFAULT 50 CHECK (max_fotos_por_invitado > 0),
    actualizado_en           TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE invitation_designs (
    event_id       UUID PRIMARY KEY REFERENCES events(id) ON DELETE CASCADE,
    plantilla      VARCHAR(50) NOT NULL DEFAULT 'boleto_neon',
    fondo_tipo     VARCHAR(20) NOT NULL DEFAULT 'degradado', -- solido | degradado | imagen | animado
    fondo_url      TEXT,
    colores        JSONB NOT NULL DEFAULT '{"primario":"#8B5CF6","secundario":"#2563EB","acento":"#C7F36B"}'::jsonb,
    fuente         VARCHAR(60) NOT NULL DEFAULT 'Plus Jakarta Sans',
    stickers_json  JSONB NOT NULL DEFAULT '[]'::jsonb,
    musica_url     TEXT,
    musica_titulo  VARCHAR(120),
    actualizado_en TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE event_pois (
    id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    event_id     UUID NOT NULL REFERENCES events(id) ON DELETE CASCADE,
    tipo         poi_type_enum NOT NULL,
    etiqueta     VARCHAR(80) NOT NULL,
    descripcion  VARCHAR(180),
    ubicacion    GEOGRAPHY(Point, 4326) NOT NULL
);

CREATE INDEX idx_event_pois_event ON event_pois (event_id);

-- ============================================================================
-- 4. ASISTENCIA, CHECK-IN (TABLA CENTRAL) Y UBICACIÓN EFÍMERA
-- ============================================================================

CREATE TABLE event_guests (
    event_id               UUID NOT NULL REFERENCES events(id) ON DELETE CASCADE,
    user_id                UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    rol                    guest_role_enum NOT NULL DEFAULT 'invitado',
    respuesta              rsvp_status_enum NOT NULL DEFAULT 'pendiente',
    acompanantes           SMALLINT NOT NULL DEFAULT 0 CHECK (acompanantes >= 0),
    estado_camino          VARCHAR(80), -- Alternativa manual sin GPS (§3.2)
    checkin_en             TIMESTAMPTZ, -- NULL = bloqueado; NOT NULL = "Llegó" (RNF-02)
    checkin_tipo           checkin_type_enum,
    checkin_aprobado_por   UUID REFERENCES users(id) ON DELETE SET NULL,
    puntos                 INTEGER NOT NULL DEFAULT 0 CHECK (puntos >= 0),
    ultimo_punto_en        TIMESTAMPTZ, -- Desempate en ranking (§5.4)
    descalificado          BOOLEAN NOT NULL DEFAULT FALSE,
    motivo_descalificacion VARCHAR(200),
    invitado_por           UUID REFERENCES users(id) ON DELETE SET NULL,
    respondido_en          TIMESTAMPTZ,
    creado_en              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (event_id, user_id),
    CONSTRAINT chk_checkin_pair CHECK (
        (checkin_en IS NULL AND checkin_tipo IS NULL)
        OR (checkin_en IS NOT NULL AND checkin_tipo IS NOT NULL)
    )
);

CREATE INDEX idx_event_guests_ranking
    ON event_guests (event_id, descalificado, puntos DESC, ultimo_punto_en ASC);

CREATE TABLE location_shares (
    event_id       UUID NOT NULL,
    user_id        UUID NOT NULL,
    posicion       GEOGRAPHY(Point, 4326) NOT NULL,
    eta_minutos    SMALLINT CHECK (eta_minutos >= 0),
    actualizado_en TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    expira_en      TIMESTAMPTZ NOT NULL, -- Se borra al hacer check-in o cerrar (§11.2)
    PRIMARY KEY (event_id, user_id),
    FOREIGN KEY (event_id, user_id) REFERENCES event_guests(event_id, user_id) ON DELETE CASCADE
);

CREATE INDEX idx_location_shares_pos ON location_shares USING GIST (posicion);

-- ============================================================================
-- 5. CÁMARA, ÁLBUM, CHAT Y MODERACIÓN
-- ============================================================================

CREATE TABLE photos (
    id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    event_id       UUID NOT NULL REFERENCES events(id) ON DELETE CASCADE,
    autor_id       UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    url            TEXT NOT NULL, -- Ruta en S3/Firebase Storage (URL firmada temporal)
    album          album_type_enum NOT NULL,
    estado         photo_status_enum NOT NULL DEFAULT 'pendiente',
    hash           CHAR(64) NOT NULL, -- SHA-256 para detectar duplicados (§5.4)
    marco_aplicado VARCHAR(50),
    tomada_en      TIMESTAMPTZ NOT NULL,
    moderado_por   UUID REFERENCES users(id) ON DELETE SET NULL,
    moderado_en    TIMESTAMPTZ,
    FOREIGN KEY (event_id, autor_id) REFERENCES event_guests(event_id, user_id) ON DELETE CASCADE,
    CONSTRAINT uq_photo_event_hash UNIQUE (event_id, hash)
);

CREATE INDEX idx_photos_event_estado ON photos (event_id, estado, tomada_en DESC);

CREATE TABLE messages (
    id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    event_id       UUID NOT NULL REFERENCES events(id) ON DELETE CASCADE,
    autor_id       UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    texto          TEXT,
    imagen_url     TEXT,
    encuesta_json  JSONB,
    fijado         BOOLEAN NOT NULL DEFAULT FALSE,
    oculto         BOOLEAN NOT NULL DEFAULT FALSE,
    enviado_en     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    FOREIGN KEY (event_id, autor_id) REFERENCES event_guests(event_id, user_id) ON DELETE CASCADE,
    CONSTRAINT chk_message_content CHECK (
        texto IS NOT NULL OR imagen_url IS NOT NULL OR encuesta_json IS NOT NULL
    )
);

CREATE INDEX idx_messages_event_time ON messages (event_id, enviado_en DESC);

CREATE TABLE content_reports (
    id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    event_id       UUID NOT NULL REFERENCES events(id) ON DELETE CASCADE,
    reportado_por  UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    photo_id       UUID REFERENCES photos(id) ON DELETE CASCADE,
    message_id     UUID REFERENCES messages(id) ON DELETE CASCADE,
    motivo         VARCHAR(200) NOT NULL,
    ocultado       BOOLEAN NOT NULL DEFAULT FALSE,
    resuelto_por   UUID REFERENCES users(id) ON DELETE SET NULL,
    creado_en      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_report_target_xor CHECK (
        (photo_id IS NOT NULL AND message_id IS NULL)
        OR (photo_id IS NULL AND message_id IS NOT NULL)
    )
);

-- ============================================================================
-- 6. MÚSICA Y PLAYLIST COLABORATIVA
-- ============================================================================

CREATE TABLE songs (
    id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    event_id       UUID NOT NULL REFERENCES events(id) ON DELETE CASCADE,
    propuesto_por  UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    titulo         VARCHAR(140) NOT NULL,
    artista        VARCHAR(120) NOT NULL,
    proveedor      music_provider_enum NOT NULL DEFAULT 'spotify',
    proveedor_id   VARCHAR(100) NOT NULL,
    caratula_url   TEXT,
    votos_count    INTEGER NOT NULL DEFAULT 1,
    creado_en      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    FOREIGN KEY (event_id, propuesto_por) REFERENCES event_guests(event_id, user_id) ON DELETE CASCADE,
    CONSTRAINT uq_song_event_provider UNIQUE (event_id, proveedor, proveedor_id)
);

CREATE TABLE song_votes (
    song_id    UUID NOT NULL REFERENCES songs(id) ON DELETE CASCADE,
    user_id    UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    votado_en  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (song_id, user_id)
);

-- ============================================================================
-- 7. GAMIFICACIÓN, RETOS, LOGROS, PREMIOS Y ENCUESTA FINAL
-- ============================================================================

CREATE TABLE challenges (
    id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    event_id          UUID NOT NULL REFERENCES events(id) ON DELETE CASCADE,
    tipo              challenge_type_enum NOT NULL,
    titulo            VARCHAR(140) NOT NULL,
    descripcion       TEXT,
    puntos            INTEGER NOT NULL DEFAULT 100 CHECK (puntos >= 0),
    bonus_rapidez_max INTEGER NOT NULL DEFAULT 0 CHECK (bonus_rapidez_max >= 0),
    inicio            TIMESTAMPTZ,
    fin               TIMESTAMPTZ,
    limite_ganadores  INTEGER CHECK (limite_ganadores IS NULL OR limite_ganadores > 0),
    estado            challenge_status_enum NOT NULL DEFAULT 'borrador',
    creado_en         TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE challenge_items (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    challenge_id        UUID NOT NULL REFERENCES challenges(id) ON DELETE CASCADE,
    orden               SMALLINT NOT NULL,
    enunciado           TEXT NOT NULL, -- Pregunta quiz, categoría votación, frase bingo o ítem
    opciones_json       JSONB,
    respuesta_correcta  VARCHAR(120),
    qr_secreto_hash     CHAR(64),
    tiempo_limite_seg   SMALLINT NOT NULL DEFAULT 15 CHECK (tiempo_limite_seg BETWEEN 5 AND 300)
);

CREATE TABLE challenge_entries (
    id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    challenge_id      UUID NOT NULL REFERENCES challenges(id) ON DELETE CASCADE,
    item_id           UUID REFERENCES challenge_items(id) ON DELETE CASCADE,
    user_id           UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    foto_id           UUID REFERENCES photos(id) ON DELETE SET NULL,
    respuesta         TEXT,
    tiempo_ms         INTEGER CHECK (tiempo_ms IS NULL OR tiempo_ms >= 0),
    estado            entry_status_enum NOT NULL DEFAULT 'pendiente',
    puntos_otorgados  INTEGER NOT NULL DEFAULT 0 CHECK (puntos_otorgados >= 0),
    validado_por      UUID REFERENCES users(id) ON DELETE SET NULL,
    motivo_anulacion  VARCHAR(200),
    enviado_en        TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Una evidencia por reto (o ítem de reto) y por persona (§5.4)
CREATE UNIQUE INDEX uq_challenge_entry_user_item
    ON challenge_entries (challenge_id, COALESCE(item_id, '00000000-0000-0000-0000-000000000000'::uuid), user_id);

CREATE TABLE achievements (
    id                   UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    codigo               VARCHAR(40) NOT NULL UNIQUE,
    nombre               VARCHAR(80) NOT NULL,
    descripcion          VARCHAR(200) NOT NULL,
    nivel                achievement_level_enum NOT NULL,
    es_permanente_perfil BOOLEAN NOT NULL DEFAULT FALSE,
    icono                VARCHAR(60) NOT NULL
);

CREATE TABLE user_achievements (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    achievement_id  UUID NOT NULL REFERENCES achievements(id) ON DELETE RESTRICT,
    event_id        UUID REFERENCES events(id) ON DELETE SET NULL,
    desbloqueado_en TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX uq_user_achievement_scope
    ON user_achievements (user_id, achievement_id, COALESCE(event_id, '00000000-0000-0000-0000-000000000000'::uuid));

CREATE TABLE rewards (
    id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    event_id     UUID NOT NULL REFERENCES events(id) ON DELETE CASCADE,
    tipo         reward_type_enum NOT NULL,
    titulo       VARCHAR(120) NOT NULL,
    descripcion  TEXT NOT NULL,
    oculto       BOOLEAN NOT NULL DEFAULT FALSE,
    ganador_id   UUID REFERENCES users(id) ON DELETE SET NULL,
    revelado_en  TIMESTAMPTZ,
    creado_en    TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE event_feedback (
    event_id      UUID NOT NULL,
    user_id       UUID NOT NULL,
    calificacion  SMALLINT NOT NULL CHECK (calificacion BETWEEN 1 AND 5),
    creado_en     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (event_id, user_id),
    FOREIGN KEY (event_id, user_id) REFERENCES event_guests(event_id, user_id) ON DELETE CASCADE
);

-- ============================================================================
-- 8. REGLAS DE NEGOCIO EN BASE DE DATOS (TRIGGERS RNF-02 Y AUTO-LIMPIEZA §11.2)
-- ============================================================================

-- RNF-02: Impide subir fotos o participar en retos sin estado "Llegó" (checkin_en IS NOT NULL)
CREATE OR REPLACE FUNCTION fn_enforce_checkin_before_live_action()
RETURNS TRIGGER AS $$
DECLARE
    v_checkin TIMESTAMPTZ;
    v_event_id UUID;
BEGIN
    IF TG_TABLE_NAME = 'photos' THEN
        v_event_id := NEW.event_id;
        SELECT checkin_en INTO v_checkin
        FROM event_guests
        WHERE event_id = v_event_id AND user_id = NEW.autor_id;
    ELSIF TG_TABLE_NAME = 'challenge_entries' THEN
        SELECT c.event_id INTO v_event_id FROM challenges c WHERE c.id = NEW.challenge_id;
        SELECT checkin_en INTO v_checkin
        FROM event_guests
        WHERE event_id = v_event_id AND user_id = NEW.user_id;
    END IF;

    IF v_checkin IS NULL THEN
        RAISE EXCEPTION 'RNF-02: El invitado debe registrar su check-in (Llegó) antes de subir fotos o participar en retos.';
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_photos_require_checkin
    BEFORE INSERT ON photos
    FOR EACH ROW EXECUTE FUNCTION fn_enforce_checkin_before_live_action();

CREATE TRIGGER trg_entries_require_checkin
    BEFORE INSERT ON challenge_entries
    FOR EACH ROW EXECUTE FUNCTION fn_enforce_checkin_before_live_action();

-- §11.2: Elimina la ubicación en vivo automáticamente al registrar check-in
CREATE OR REPLACE FUNCTION fn_clear_location_on_checkin()
RETURNS TRIGGER AS $$
BEGIN
    IF OLD.checkin_en IS NULL AND NEW.checkin_en IS NOT NULL THEN
        DELETE FROM location_shares
        WHERE event_id = NEW.event_id AND user_id = NEW.user_id;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_clear_location_after_checkin
    AFTER UPDATE OF checkin_en ON event_guests
    FOR EACH ROW EXECUTE FUNCTION fn_clear_location_on_checkin();

-- Seed inicial del catálogo oficial de logros (§5.2)
INSERT INTO achievements (codigo, nombre, descripcion, nivel, es_permanente_perfil, icono) VALUES
('FIRST_ARRIVAL',   'Primero en llegar',   'Primer check-in del evento',            'bronce', FALSE, 'zap'),
('PAPARAZZI',       'Paparazzi',           '20 fotos aprobadas en un evento',       'plata',  FALSE, 'camera'),
('BRAINBOX',        'Cerebrito',           'Ganar un quiz en vivo',                 'plata',  FALSE, 'brain'),
('LIGHTNING',       'Relámpago',           'Completar 3 misiones relámpago',        'oro',    FALSE, 'flame'),
('PARTY_SOUL',      'Alma de la fiesta',   'Ganar una votación de la fiesta',       'oro',    FALSE, 'sparkles'),
('NIGHT_CHAMPION',  'Campeón de la noche', 'Primer lugar del ranking al cierre',    'oro',    FALSE, 'trophy'),
('FREQUENT_GUEST',  'Fiestero frecuente',  'Asistir a 10 eventos con check-in',     'perfil', TRUE,  'ticket');
