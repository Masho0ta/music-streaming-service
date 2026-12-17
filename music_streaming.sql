--
-- PostgreSQL database dump
--

-- Dumped from database version 18.6
-- Dumped by pg_dump version 18.6

-- Started on 2026-12-17 20:01:41

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- TOC entry 5 (class 2615 OID 18828)
-- Name: public; Type: SCHEMA; Schema: -; Owner: -
--

-- *not* creating schema, since initdb creates it


--
-- TOC entry 5372 (class 0 OID 0)
-- Dependencies: 5
-- Name: SCHEMA public; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA public IS '';


--
-- TOC entry 986 (class 1247 OID 19359)
-- Name: moderation_result; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.moderation_result AS ENUM (
    'Одобрен',
    'Отклонён',
    'Снят'
);


--
-- TOC entry 956 (class 1247 OID 19166)
-- Name: person_role; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.person_role AS ENUM (
    'Автор музыки',
    'Автор текста'
);


--
-- TOC entry 965 (class 1247 OID 19208)
-- Name: playlist_kind; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.playlist_kind AS ENUM (
    'Пользовательский',
    'Редакционный'
);


--
-- TOC entry 947 (class 1247 OID 19085)
-- Name: track_status; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.track_status AS ENUM (
    'На модерации',
    'Опубликован',
    'Отклонён',
    'Снят'
);


--
-- TOC entry 268 (class 1255 OID 19414)
-- Name: check_album_immutable(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.check_album_immutable() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM playlist p
        WHERE p.playlist_id = COALESCE(NEW.playlist_id, OLD.playlist_id)
          AND (album IS TRUE OR compilation IS TRUE)
    ) THEN
        RAISE EXCEPTION 'Нельзя изменять состав опубликованного альбома или сборника';
    END IF;

    RETURN COALESCE(NEW, OLD);
END;
$$;


--
-- TOC entry 269 (class 1255 OID 19416)
-- Name: check_private_or_blocked(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.check_private_or_blocked() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
	IF EXISTS (
		SELECT 1
		FROM playlist p
		WHERE p.playlist_id = NEW.playlist_id
		AND (is_blocked IS TRUE OR is_private IS TRUE)
	) THEN
		RAISE EXCEPTION 'Плейлист не может быть добавлен так как он заблокирован или приватен';
	END IF;

	RETURN NEW;
END;
$$;


--
-- TOC entry 265 (class 1255 OID 19408)
-- Name: check_refund_amount(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.check_refund_amount() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
	IF EXISTS (
		SELECT 1
		FROM payment p
		WHERE p.payment_id = NEW.payment_id
			AND p.amount < NEW.amount + (
				SELECT COALESCE(SUM(r.amount), 0)
				FROM refund r
				WHERE r.payment_id = NEW.payment_id
					AND r.refund_id IS DISTINCT FROM NEW.refund_id
			)
		
	) THEN
		RAISE EXCEPTION 'Сумма возврата превышает сумму платежа';
	END IF;
	RETURN NEW;
END;
$$;


--
-- TOC entry 266 (class 1255 OID 19410)
-- Name: check_subscription_overlap(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.check_subscription_overlap() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
	IF EXISTS (
		SELECT 1
		FROM subscription s
		WHERE s.user_id = NEW.user_id
			AND s.subscription_id IS DISTINCT FROM NEW.subscription_id
			AND s.started_at < COALESCE(NEW.cancelled_at, NEW.expires_at)
			AND COALESCE(s.cancelled_at, s.expires_at) > NEW.started_at
	) THEN
		RAISE EXCEPTION 'У пользователя уже есть активная подписка на этот период';
	END IF;
	RETURN NEW;
END;
$$;


--
-- TOC entry 267 (class 1255 OID 19412)
-- Name: check_track_representative(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.check_track_representative() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM artist_representative a
        WHERE a.user_id = NEW.proposed_by
          AND a.artist_id = NEW.main_artist_id
    ) THEN
        RAISE EXCEPTION 'Пользователь не является представителем этого исполнителя';
    END IF;
    RETURN NEW;
END;
$$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- TOC entry 264 (class 1259 OID 19391)
-- Name: action_log; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.action_log (
    log_id integer NOT NULL,
    user_id integer NOT NULL,
    action character varying(100) NOT NULL,
    object_type character varying(50) NOT NULL,
    object_id integer NOT NULL,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL
);


--
-- TOC entry 263 (class 1259 OID 19390)
-- Name: action_log_log_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.action_log ALTER COLUMN log_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.action_log_log_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 224 (class 1259 OID 18851)
-- Name: age_rating; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.age_rating (
    age_rating_id integer NOT NULL,
    code character varying(10) NOT NULL,
    min_age smallint NOT NULL,
    CONSTRAINT age_rating_min_age_check CHECK ((min_age >= 0))
);


--
-- TOC entry 223 (class 1259 OID 18850)
-- Name: age_rating_age_rating_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.age_rating ALTER COLUMN age_rating_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.age_rating_age_rating_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 230 (class 1259 OID 18889)
-- Name: app_user; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.app_user (
    user_id integer NOT NULL,
    phone character varying(20),
    email character varying(100),
    password character varying(150) NOT NULL,
    nickname character varying(100) NOT NULL,
    birth_date date NOT NULL,
    marketing_consent boolean DEFAULT false NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    pd_consent_at timestamp without time zone NOT NULL,
    CONSTRAINT user_contact CHECK (((phone IS NOT NULL) OR (email IS NOT NULL))),
    CONSTRAINT user_email CHECK (((email IS NULL) OR ((email)::text ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'::text))),
    CONSTRAINT user_phone CHECK (((phone IS NULL) OR ((phone)::text ~ '^\+[1-9][0-9]{7,14}$'::text)))
);


--
-- TOC entry 229 (class 1259 OID 18888)
-- Name: app_user_user_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.app_user ALTER COLUMN user_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.app_user_user_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 241 (class 1259 OID 19021)
-- Name: artist; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.artist (
    artist_id integer NOT NULL,
    name character varying(200) NOT NULL,
    short_description character varying(500),
    image_id integer
);


--
-- TOC entry 240 (class 1259 OID 19020)
-- Name: artist_artist_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.artist ALTER COLUMN artist_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.artist_artist_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 242 (class 1259 OID 19039)
-- Name: artist_representative; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.artist_representative (
    user_id integer NOT NULL,
    artist_id integer NOT NULL
);


--
-- TOC entry 244 (class 1259 OID 19057)
-- Name: artist_user_count; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.artist_user_count (
    artist_user_count_id integer NOT NULL,
    artist_id integer NOT NULL,
    period_month date NOT NULL,
    users_count integer NOT NULL,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT artist_user_count_users_count_check CHECK ((users_count >= 0))
);


--
-- TOC entry 243 (class 1259 OID 19056)
-- Name: artist_user_count_artist_user_count_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.artist_user_count ALTER COLUMN artist_user_count_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.artist_user_count_artist_user_count_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 260 (class 1259 OID 19340)
-- Name: chart_entry; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.chart_entry (
    period_month date NOT NULL,
    track_id integer NOT NULL,
    "position" smallint NOT NULL,
    plays_count integer NOT NULL,
    CONSTRAINT chart_entry_plays_count_check CHECK ((plays_count >= 0)),
    CONSTRAINT chart_entry_position_check CHECK (("position" > 0))
);


--
-- TOC entry 257 (class 1259 OID 19298)
-- Name: favorite_playlist; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.favorite_playlist (
    user_id integer NOT NULL,
    playlist_id integer NOT NULL,
    added_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL
);


--
-- TOC entry 256 (class 1259 OID 19279)
-- Name: favorite_track; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.favorite_track (
    user_id integer NOT NULL,
    track_id integer NOT NULL,
    added_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL
);


--
-- TOC entry 222 (class 1259 OID 18841)
-- Name: genre; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.genre (
    genre_id integer NOT NULL,
    name character varying(100) NOT NULL
);


--
-- TOC entry 221 (class 1259 OID 18840)
-- Name: genre_genre_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.genre ALTER COLUMN genre_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.genre_genre_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 239 (class 1259 OID 19001)
-- Name: image; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.image (
    image_id integer NOT NULL,
    url character varying(500) NOT NULL,
    uploaded_by integer,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT image_url_abs CHECK ((((url)::text ~~ 'http://%'::text) OR ((url)::text ~~ 'https://%'::text)))
);


--
-- TOC entry 238 (class 1259 OID 19000)
-- Name: image_image_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.image ALTER COLUMN image_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.image_image_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 226 (class 1259 OID 18865)
-- Name: label; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.label (
    label_id integer NOT NULL,
    name character varying(200) NOT NULL
);


--
-- TOC entry 225 (class 1259 OID 18864)
-- Name: label_label_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.label ALTER COLUMN label_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.label_label_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 259 (class 1259 OID 19318)
-- Name: listening; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.listening (
    listening_id integer NOT NULL,
    user_id integer NOT NULL,
    track_id integer NOT NULL,
    started_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    seconds_played integer NOT NULL,
    CONSTRAINT listening_seconds_played_check CHECK ((seconds_played >= 0))
);


--
-- TOC entry 258 (class 1259 OID 19317)
-- Name: listening_listening_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.listening ALTER COLUMN listening_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.listening_listening_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 252 (class 1259 OID 19190)
-- Name: lyric; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.lyric (
    lyric_id integer NOT NULL,
    track_id integer NOT NULL,
    text text NOT NULL
);


--
-- TOC entry 251 (class 1259 OID 19189)
-- Name: lyric_lyric_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.lyric ALTER COLUMN lyric_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.lyric_lyric_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 262 (class 1259 OID 19366)
-- Name: moderation_decision; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.moderation_decision (
    decision_id integer NOT NULL,
    track_id integer NOT NULL,
    moderator_id integer NOT NULL,
    decision public.moderation_result NOT NULL,
    reason character varying(500),
    decided_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT moderation_reason CHECK (((decision = 'Одобрен'::public.moderation_result) OR (reason IS NOT NULL)))
);


--
-- TOC entry 261 (class 1259 OID 19365)
-- Name: moderation_decision_decision_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.moderation_decision ALTER COLUMN decision_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.moderation_decision_decision_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 235 (class 1259 OID 18955)
-- Name: payment; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.payment (
    payment_id integer NOT NULL,
    user_id integer NOT NULL,
    subscription_id integer NOT NULL,
    amount numeric(10,2) NOT NULL,
    paid_at timestamp without time zone NOT NULL,
    external_id character varying(255) NOT NULL,
    CONSTRAINT payment_amount_check CHECK ((amount >= (0)::numeric))
);


--
-- TOC entry 234 (class 1259 OID 18954)
-- Name: payment_payment_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.payment ALTER COLUMN payment_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.payment_payment_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 246 (class 1259 OID 19077)
-- Name: person; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.person (
    person_id integer NOT NULL,
    name character varying(200) NOT NULL
);


--
-- TOC entry 245 (class 1259 OID 19076)
-- Name: person_person_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.person ALTER COLUMN person_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.person_person_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 254 (class 1259 OID 19214)
-- Name: playlist; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.playlist (
    playlist_id integer NOT NULL,
    title character varying(200) NOT NULL,
    image_id integer,
    description character varying(500),
    kind public.playlist_kind NOT NULL,
    created_by integer NOT NULL,
    is_blocked boolean DEFAULT false NOT NULL,
    is_private boolean DEFAULT false NOT NULL,
    album boolean DEFAULT false NOT NULL,
    compilation boolean DEFAULT false NOT NULL,
    main_artist_id integer,
    release_date date,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT playlist_album CHECK ((((album = true) AND (main_artist_id IS NOT NULL) AND (release_date IS NOT NULL)) OR ((album = false) AND (main_artist_id IS NULL)))),
    CONSTRAINT playlist_dates CHECK ((updated_at >= created_at)),
    CONSTRAINT playlist_editorial CHECK ((((album = false) AND (compilation = false)) OR (kind = 'Редакционный'::public.playlist_kind))),
    CONSTRAINT playlist_flags CHECK ((NOT ((album = true) AND (compilation = true))))
);


--
-- TOC entry 253 (class 1259 OID 19213)
-- Name: playlist_playlist_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.playlist ALTER COLUMN playlist_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.playlist_playlist_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 255 (class 1259 OID 19256)
-- Name: playlist_track; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.playlist_track (
    playlist_id integer NOT NULL,
    track_id integer NOT NULL,
    "position" smallint NOT NULL,
    added_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT playlist_track_position_check CHECK (("position" > 0))
);


--
-- TOC entry 237 (class 1259 OID 18982)
-- Name: refund; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.refund (
    refund_id integer NOT NULL,
    payment_id integer NOT NULL,
    amount numeric(10,2) NOT NULL,
    reason character varying(200),
    refunded_at timestamp without time zone NOT NULL,
    external_id character varying(255) NOT NULL,
    CONSTRAINT refund_amount_check CHECK ((amount > (0)::numeric))
);


--
-- TOC entry 236 (class 1259 OID 18981)
-- Name: refund_refund_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.refund ALTER COLUMN refund_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.refund_refund_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 220 (class 1259 OID 18831)
-- Name: role; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.role (
    role_id integer NOT NULL,
    name character varying(50) NOT NULL
);


--
-- TOC entry 219 (class 1259 OID 18830)
-- Name: role_role_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.role ALTER COLUMN role_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.role_role_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 233 (class 1259 OID 18932)
-- Name: subscription; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.subscription (
    subscription_id integer NOT NULL,
    user_id integer NOT NULL,
    plan_id integer NOT NULL,
    started_at timestamp without time zone NOT NULL,
    expires_at timestamp without time zone NOT NULL,
    cancelled_at timestamp without time zone,
    CONSTRAINT subscription_cancel CHECK (((cancelled_at IS NULL) OR (cancelled_at >= started_at))),
    CONSTRAINT subscription_dates CHECK ((expires_at > started_at))
);


--
-- TOC entry 228 (class 1259 OID 18875)
-- Name: subscription_plan; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.subscription_plan (
    plan_id integer NOT NULL,
    name character varying(100) NOT NULL,
    price numeric(10,2) NOT NULL,
    period_days smallint NOT NULL,
    CONSTRAINT subscription_plan_period_days_check CHECK ((period_days > 0)),
    CONSTRAINT subscription_plan_price_check CHECK ((price >= (0)::numeric))
);


--
-- TOC entry 227 (class 1259 OID 18874)
-- Name: subscription_plan_plan_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.subscription_plan ALTER COLUMN plan_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.subscription_plan_plan_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 232 (class 1259 OID 18931)
-- Name: subscription_subscription_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.subscription ALTER COLUMN subscription_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.subscription_subscription_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 248 (class 1259 OID 19094)
-- Name: track; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.track (
    track_id integer NOT NULL,
    title character varying(200) NOT NULL,
    main_artist_id integer NOT NULL,
    audio_url character varying(500) NOT NULL,
    duration_sec smallint NOT NULL,
    image_id integer,
    age_rating_id integer NOT NULL,
    genre_id integer NOT NULL,
    label_id integer,
    phonogram_source character varying(200),
    status public.track_status DEFAULT 'На модерации'::public.track_status NOT NULL,
    proposed_by integer NOT NULL,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    published_at date,
    CONSTRAINT track_audio_abs CHECK ((((audio_url)::text ~~ 'http://%'::text) OR ((audio_url)::text ~~ 'https://%'::text))),
    CONSTRAINT track_duration_sec_check CHECK ((duration_sec > 0)),
    CONSTRAINT track_published CHECK (((status <> 'Опубликован'::public.track_status) OR (published_at IS NOT NULL)))
);


--
-- TOC entry 249 (class 1259 OID 19146)
-- Name: track_featured_artist; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.track_featured_artist (
    track_id integer NOT NULL,
    artist_id integer NOT NULL,
    "position" smallint NOT NULL,
    CONSTRAINT track_featured_artist_position_check CHECK (("position" > 0))
);


--
-- TOC entry 250 (class 1259 OID 19171)
-- Name: track_person; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.track_person (
    track_id integer NOT NULL,
    person_id integer NOT NULL,
    role public.person_role NOT NULL
);


--
-- TOC entry 247 (class 1259 OID 19093)
-- Name: track_track_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.track ALTER COLUMN track_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.track_track_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- TOC entry 231 (class 1259 OID 18914)
-- Name: user_role; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_role (
    user_id integer NOT NULL,
    role_id integer NOT NULL
);


--
-- TOC entry 5366 (class 0 OID 19391)
-- Dependencies: 264
-- Data for Name: action_log; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (1, 3, 'Одобрение трека', 'track', 1, '2026-12-03 01:24:25.005225');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (2, 4, 'Создание альбома', 'playlist', 2, '2026-12-03 01:24:25.005225');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (3, 3, 'Одобрение трека', 'track', 6, '2026-12-16 15:57:30.134963');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (4, 4, 'Оформление возврата', 'refund', 3, '2026-12-16 16:00:39.534447');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (5, 3, 'изменение', 'track', 8, '2026-12-16 16:16:00.533057');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (6, 3, 'изменение', 'track', 8, '2026-12-16 16:16:08.315792');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (7, 4, 'изменение', 'track', 8, '2026-12-16 16:16:50.950705');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (8, 4, 'создание', 'image', 3, '2026-12-16 16:21:31.499431');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (9, 4, 'изменение', 'image', 3, '2026-12-16 16:21:42.972206');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (10, 4, 'изменение', 'artist', 2, '2026-12-16 16:22:04.598861');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (11, 4, 'изменение', 'artist', 2, '2026-12-16 16:22:19.356822');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (12, 4, 'изменение', 'image', 3, '2026-12-16 16:23:14.595371');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (13, 4, 'создание', 'image', 4, '2026-12-16 16:24:05.76882');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (14, 4, 'изменение', 'artist', 5, '2026-12-16 16:24:25.927145');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (15, 4, 'изменение', 'app_user', 1, '2026-12-16 16:26:36.578337');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (16, 4, 'создание', 'artist', 7, '2026-12-16 16:43:05.109398');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (17, 3, 'создание', 'moderation_decision', 6, '2026-12-17 17:17:02.643219');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (18, 3, 'решение модерации: Одобрен', 'track', 2, '2026-12-17 17:17:02.643219');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (19, 4, 'создание', 'artist', 8, '2026-12-17 18:12:53.735623');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (20, 4, 'создание', 'artist', 9, '2026-12-17 18:13:57.926562');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (21, 3, 'создание', 'moderation_decision', 7, '2026-12-17 18:28:43.239617');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (22, 3, 'решение модерации: Отклонён', 'track', 10, '2026-12-17 18:28:43.239617');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (23, 4, 'назначение представителя', 'artist', 8, '2026-12-17 18:30:43.740284');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (24, 4, 'назначение представителя', 'artist', 9, '2026-12-17 18:34:41.10946');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (25, 3, 'создание', 'moderation_decision', 8, '2026-12-17 18:41:03.216665');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (26, 3, 'решение модерации: Одобрен', 'track', 11, '2026-12-17 18:41:03.216665');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (27, 4, 'создание', 'subscription', 4, '2026-12-17 18:49:47.34681');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (28, 3, 'создание', 'moderation_decision', 9, '2026-12-17 19:26:49.309686');
INSERT INTO public.action_log (log_id, user_id, action, object_type, object_id, created_at) OVERRIDING SYSTEM VALUE VALUES (29, 3, 'решение модерации: Одобрен', 'track', 12, '2026-12-17 19:26:49.309686');


--
-- TOC entry 5326 (class 0 OID 18851)
-- Dependencies: 224
-- Data for Name: age_rating; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.age_rating (age_rating_id, code, min_age) OVERRIDING SYSTEM VALUE VALUES (1, '0+', 0);
INSERT INTO public.age_rating (age_rating_id, code, min_age) OVERRIDING SYSTEM VALUE VALUES (2, '6+', 6);
INSERT INTO public.age_rating (age_rating_id, code, min_age) OVERRIDING SYSTEM VALUE VALUES (3, '12+', 12);
INSERT INTO public.age_rating (age_rating_id, code, min_age) OVERRIDING SYSTEM VALUE VALUES (4, '16+', 16);
INSERT INTO public.age_rating (age_rating_id, code, min_age) OVERRIDING SYSTEM VALUE VALUES (5, '18+', 18);


--
-- TOC entry 5332 (class 0 OID 18889)
-- Dependencies: 230
-- Data for Name: app_user; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.app_user (user_id, phone, email, password, nickname, birth_date, marketing_consent, is_active, created_at, pd_consent_at) OVERRIDING SYSTEM VALUE VALUES (2, '+79992223344', 'mia@jackrabbit.ru', 'royale_with_cheese', 'mia_wallace', '1995-07-19', false, true, '2026-12-03 00:37:35.328071', '2026-01-11 11:30:00');
INSERT INTO public.app_user (user_id, phone, email, password, nickname, birth_date, marketing_consent, is_active, created_at, pd_consent_at) OVERRIDING SYSTEM VALUE VALUES (3, NULL, 'kd6_37@lapd.ru', 'baseline_test', 'officer_k', '1991-02-25', false, true, '2026-12-03 00:37:35.328071', '2026-01-05 09:00:00');
INSERT INTO public.app_user (user_id, phone, email, password, nickname, birth_date, marketing_consent, is_active, created_at, pd_consent_at) OVERRIDING SYSTEM VALUE VALUES (4, '+79994445566', 'bateman@pierce.ru', 'dorsia_830', 'patrick_bateman', '1994-11-08', true, true, '2026-12-03 00:37:35.328071', '2026-01-06 14:15:00');
INSERT INTO public.app_user (user_id, phone, email, password, nickname, birth_date, marketing_consent, is_active, created_at, pd_consent_at) OVERRIDING SYSTEM VALUE VALUES (6, NULL, 'jonny_silverhand@gmail.com', 'pbkdf2:sha256:1000000$CWT9vQm6gUsSiI8R$ff5bd3d1e716b090da3b98b9fb339ef1759254d57e633576aba2f5407b288ad0', 'JonnySilverhand', '2001-01-01', false, true, '2026-12-16 16:07:54.20054', '2026-12-16 16:07:54.20054');
INSERT INTO public.app_user (user_id, phone, email, password, nickname, birth_date, marketing_consent, is_active, created_at, pd_consent_at) OVERRIDING SYSTEM VALUE VALUES (1, '+79991112233', 'soap@paperstreet.ru', 'project_mayhem', 'tylerderden', '1999-01-12', true, true, '2026-12-03 00:37:35.328071', '2026-01-10 10:00:00');
INSERT INTO public.app_user (user_id, phone, email, password, nickname, birth_date, marketing_consent, is_active, created_at, pd_consent_at) OVERRIDING SYSTEM VALUE VALUES (7, NULL, 'benan@gmail.com', 'pbkdf2:sha256:1000000$JJFCvmvQJtEBQ2dk$3936de55e207ef8b3cf0ecdc713f9dad8ed3b38e09018ad1c4764869e879d2d3', 'benan', '2007-07-09', true, true, '2026-12-17 18:47:05.998112', '2026-12-17 18:47:05.998112');


--
-- TOC entry 5343 (class 0 OID 19021)
-- Dependencies: 241
-- Data for Name: artist; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.artist (artist_id, name, short_description, image_id) OVERRIDING SYSTEM VALUE VALUES (1, 'Crystal Castles', 'Канадская электронная группа из Торонто', 1);
INSERT INTO public.artist (artist_id, name, short_description, image_id) OVERRIDING SYSTEM VALUE VALUES (3, 'BONES', 'Американский андеграунд-рэпер, основатель TeamSESH', NULL);
INSERT INTO public.artist (artist_id, name, short_description, image_id) OVERRIDING SYSTEM VALUE VALUES (4, 'Black Sabbath', 'Британская рок-группа, основатели хэви-метала', NULL);
INSERT INTO public.artist (artist_id, name, short_description, image_id) OVERRIDING SYSTEM VALUE VALUES (6, 'Слава КПСС', 'Российский хип-хоп исполнитель и баттл-рэпер', NULL);
INSERT INTO public.artist (artist_id, name, short_description, image_id) OVERRIDING SYSTEM VALUE VALUES (2, 'Radiohead', 'Британская рок-группа из Оксфордшира', 3);
INSERT INTO public.artist (artist_id, name, short_description, image_id) OVERRIDING SYSTEM VALUE VALUES (5, 'David Bowie', 'Британский рок-музыкант и автор песен', 4);
INSERT INTO public.artist (artist_id, name, short_description, image_id) OVERRIDING SYSTEM VALUE VALUES (7, 'Yung Lean', 'Шведский рэп-исполнитель. Стал популярным благодаря YouTube.', NULL);
INSERT INTO public.artist (artist_id, name, short_description, image_id) OVERRIDING SYSTEM VALUE VALUES (8, 'Molchat Doma', 'Белорусская постпанк-группа из Минска, сочетающая в своём творчестве синти-поп и нью-вейв.', 6);
INSERT INTO public.artist (artist_id, name, short_description, image_id) OVERRIDING SYSTEM VALUE VALUES (9, 'Ploho', 'Новосибирская постпанк-группа, основанная в 2013 году. Считается представителем «новой русской волны» 2010-х. С 2016 года у группы появился сайд-проект Bitcevsky Park, играющий «холодный» и более мрачный пост-панк.', 7);


--
-- TOC entry 5344 (class 0 OID 19039)
-- Dependencies: 242
-- Data for Name: artist_representative; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.artist_representative (user_id, artist_id) VALUES (2, 1);
INSERT INTO public.artist_representative (user_id, artist_id) VALUES (2, 2);
INSERT INTO public.artist_representative (user_id, artist_id) VALUES (2, 3);
INSERT INTO public.artist_representative (user_id, artist_id) VALUES (2, 4);
INSERT INTO public.artist_representative (user_id, artist_id) VALUES (2, 5);
INSERT INTO public.artist_representative (user_id, artist_id) VALUES (2, 6);
INSERT INTO public.artist_representative (user_id, artist_id) VALUES (4, 1);
INSERT INTO public.artist_representative (user_id, artist_id) VALUES (4, 3);
INSERT INTO public.artist_representative (user_id, artist_id) VALUES (4, 4);
INSERT INTO public.artist_representative (user_id, artist_id) VALUES (4, 6);
INSERT INTO public.artist_representative (user_id, artist_id) VALUES (4, 2);
INSERT INTO public.artist_representative (user_id, artist_id) VALUES (4, 5);
INSERT INTO public.artist_representative (user_id, artist_id) VALUES (4, 7);
INSERT INTO public.artist_representative (user_id, artist_id) VALUES (2, 9);


--
-- TOC entry 5346 (class 0 OID 19057)
-- Dependencies: 244
-- Data for Name: artist_user_count; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.artist_user_count (artist_user_count_id, artist_id, period_month, users_count, created_at) OVERRIDING SYSTEM VALUE VALUES (2, 2, '2026-01-01', 720, '2026-12-03 01:22:45.258692');
INSERT INTO public.artist_user_count (artist_user_count_id, artist_id, period_month, users_count, created_at) OVERRIDING SYSTEM VALUE VALUES (1, 1, '2026-01-01', 900, '2026-12-03 01:22:45.258692');


--
-- TOC entry 5362 (class 0 OID 19340)
-- Dependencies: 260
-- Data for Name: chart_entry; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.chart_entry (period_month, track_id, "position", plays_count) VALUES ('2026-01-01', 1, 1, 1600);
INSERT INTO public.chart_entry (period_month, track_id, "position", plays_count) VALUES ('2026-01-01', 2, 2, 1250);


--
-- TOC entry 5359 (class 0 OID 19298)
-- Dependencies: 257
-- Data for Name: favorite_playlist; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.favorite_playlist (user_id, playlist_id, added_at) VALUES (1, 2, '2026-12-03 01:21:06.0429');
INSERT INTO public.favorite_playlist (user_id, playlist_id, added_at) VALUES (1, 1, '2026-12-17 15:02:13.587401');
INSERT INTO public.favorite_playlist (user_id, playlist_id, added_at) VALUES (7, 1, '2026-12-17 18:50:16.560989');


--
-- TOC entry 5358 (class 0 OID 19279)
-- Dependencies: 256
-- Data for Name: favorite_track; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.favorite_track (user_id, track_id, added_at) VALUES (1, 2, '2026-12-03 01:20:40.767912');
INSERT INTO public.favorite_track (user_id, track_id, added_at) VALUES (1, 7, '2026-12-16 15:55:33.81299');
INSERT INTO public.favorite_track (user_id, track_id, added_at) VALUES (1, 4, '2026-12-17 15:44:48.637793');
INSERT INTO public.favorite_track (user_id, track_id, added_at) VALUES (1, 11, '2026-12-17 18:41:59.340178');
INSERT INTO public.favorite_track (user_id, track_id, added_at) VALUES (7, 9, '2026-12-17 18:50:49.713467');


--
-- TOC entry 5324 (class 0 OID 18841)
-- Dependencies: 222
-- Data for Name: genre; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.genre (genre_id, name) OVERRIDING SYSTEM VALUE VALUES (1, 'Синти-поп');
INSERT INTO public.genre (genre_id, name) OVERRIDING SYSTEM VALUE VALUES (2, 'Клауд-рэп');
INSERT INTO public.genre (genre_id, name) OVERRIDING SYSTEM VALUE VALUES (3, 'Альтернативный рок');
INSERT INTO public.genre (genre_id, name) OVERRIDING SYSTEM VALUE VALUES (4, 'Техно');
INSERT INTO public.genre (genre_id, name) OVERRIDING SYSTEM VALUE VALUES (5, 'Дип-соул');
INSERT INTO public.genre (genre_id, name) OVERRIDING SYSTEM VALUE VALUES (6, 'Блюз-рок');
INSERT INTO public.genre (genre_id, name) OVERRIDING SYSTEM VALUE VALUES (7, 'Гранж');
INSERT INTO public.genre (genre_id, name) OVERRIDING SYSTEM VALUE VALUES (8, 'Поп-рок');
INSERT INTO public.genre (genre_id, name) OVERRIDING SYSTEM VALUE VALUES (9, 'Латиноамериканский фолк');
INSERT INTO public.genre (genre_id, name) OVERRIDING SYSTEM VALUE VALUES (10, 'Панк-рок');
INSERT INTO public.genre (genre_id, name) OVERRIDING SYSTEM VALUE VALUES (11, 'R&B');
INSERT INTO public.genre (genre_id, name) OVERRIDING SYSTEM VALUE VALUES (12, 'Синти-рок');
INSERT INTO public.genre (genre_id, name) OVERRIDING SYSTEM VALUE VALUES (13, 'Хип-хоп');
INSERT INTO public.genre (genre_id, name) OVERRIDING SYSTEM VALUE VALUES (14, 'Шугейз');
INSERT INTO public.genre (genre_id, name) OVERRIDING SYSTEM VALUE VALUES (15, 'Постпанк');


--
-- TOC entry 5341 (class 0 OID 19001)
-- Dependencies: 239
-- Data for Name: image; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.image (image_id, url, uploaded_by, created_at) OVERRIDING SYSTEM VALUE VALUES (1, 'https://placehold.co', 2, '2026-12-03 00:55:53.138918');
INSERT INTO public.image (image_id, url, uploaded_by, created_at) OVERRIDING SYSTEM VALUE VALUES (2, 'https://placehold.co/300x300', 1, '2026-12-16 15:56:05.326426');
INSERT INTO public.image (image_id, url, uploaded_by, created_at) OVERRIDING SYSTEM VALUE VALUES (3, 'https://thumb.wikimedia.org/wikipedia/ru/thumb/6/6c/Radiohead.bends.jpg/330px-Radiohead.bends.jpg?utm_source=ru.wikipedia.org&utm_campaign=parser&utm_content=thumbnail', 4, '2026-12-16 16:21:31.499431');
INSERT INTO public.image (image_id, url, uploaded_by, created_at) OVERRIDING SYSTEM VALUE VALUES (4, 'https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcRgkawC39-R7aoNUya3kBCxZZ3KEFPB8Jwqac3pdiZIVg&s=10', 4, '2026-12-16 16:24:05.76882');
INSERT INTO public.image (image_id, url, uploaded_by, created_at) OVERRIDING SYSTEM VALUE VALUES (5, 'https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcRkmXp1DUkNKXzwkjsmlGip38dVxZevW-4hd0t7mbRCGItvWWI3qHfNbvY&s=10', 1, '2026-12-17 01:57:51.160233');
INSERT INTO public.image (image_id, url, uploaded_by, created_at) OVERRIDING SYSTEM VALUE VALUES (6, 'https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcT19qKmy4Wy1m6ZMMPpGkxlUrg7Hx0mA0QWPRVH4NOPRnQvBA46vnTDxPVV&s=10', 4, '2026-12-17 18:12:53.735623');
INSERT INTO public.image (image_id, url, uploaded_by, created_at) OVERRIDING SYSTEM VALUE VALUES (7, 'https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcQSk-E2yubLdzlJnkRb97hktSa1Nc3TuhstLhgEQXp_oCPXaIHvmVPJHus&s=10', 4, '2026-12-17 18:13:57.926562');
INSERT INTO public.image (image_id, url, uploaded_by, created_at) OVERRIDING SYSTEM VALUE VALUES (8, 'https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcRl7t2YpHBHAso00uFvkzDqJ--I4rUTdPu13OfoBQQRx2F9WtuALGmTeA&s=10', 2, '2026-12-17 18:40:13.073313');
INSERT INTO public.image (image_id, url, uploaded_by, created_at) OVERRIDING SYSTEM VALUE VALUES (9, 'https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcQSD7hFeQat6GuPzz1hv4z6lMG32lhmW9VOjm4gWyg7Kf1lQtU0wc-A05o&s=10', 2, '2026-12-17 19:18:26.349533');
INSERT INTO public.image (image_id, url, uploaded_by, created_at) OVERRIDING SYSTEM VALUE VALUES (10, 'https://iamlp.ru/upload/iblock/ab4/g48qjfg10k9a1eqossb76qbe2dwygq9q/radiohead_in_rainbows_vinyl_iamlp_1.webp', 2, '2026-12-17 19:22:59.283309');


--
-- TOC entry 5328 (class 0 OID 18865)
-- Dependencies: 226
-- Data for Name: label; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.label (label_id, name) OVERRIDING SYSTEM VALUE VALUES (1, 'Polydor / Fiction');
INSERT INTO public.label (label_id, name) OVERRIDING SYSTEM VALUE VALUES (2, 'G59 Records');
INSERT INTO public.label (label_id, name) OVERRIDING SYSTEM VALUE VALUES (3, 'Parlophone / EMI');
INSERT INTO public.label (label_id, name) OVERRIDING SYSTEM VALUE VALUES (4, 'Junior Boy''s Own');
INSERT INTO public.label (label_id, name) OVERRIDING SYSTEM VALUE VALUES (5, 'Music City');
INSERT INTO public.label (label_id, name) OVERRIDING SYSTEM VALUE VALUES (6, 'TeamSESH');
INSERT INTO public.label (label_id, name) OVERRIDING SYSTEM VALUE VALUES (7, 'East West');
INSERT INTO public.label (label_id, name) OVERRIDING SYSTEM VALUE VALUES (8, 'A&M');
INSERT INTO public.label (label_id, name) OVERRIDING SYSTEM VALUE VALUES (9, 'RCA');
INSERT INTO public.label (label_id, name) OVERRIDING SYSTEM VALUE VALUES (10, 'Gaumont Television US / Lakeshore');
INSERT INTO public.label (label_id, name) OVERRIDING SYSTEM VALUE VALUES (11, 'Ренессанс / Антихайп');
INSERT INTO public.label (label_id, name) OVERRIDING SYSTEM VALUE VALUES (12, 'Downtown / Warner');
INSERT INTO public.label (label_id, name) OVERRIDING SYSTEM VALUE VALUES (13, 'Chrysalis');
INSERT INTO public.label (label_id, name) OVERRIDING SYSTEM VALUE VALUES (14, 'The Fence');
INSERT INTO public.label (label_id, name) OVERRIDING SYSTEM VALUE VALUES (15, 'Creation Records');
INSERT INTO public.label (label_id, name) OVERRIDING SYSTEM VALUE VALUES (16, 'ГрОб Records / Выргород');
INSERT INTO public.label (label_id, name) OVERRIDING SYSTEM VALUE VALUES (17, 'Свет и Тени');


--
-- TOC entry 5361 (class 0 OID 19318)
-- Dependencies: 259
-- Data for Name: listening; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (1, 1, 1, '2026-01-20 18:00:00', 228);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (2, 1, 2, '2026-01-20 18:05:00', 238);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (3, 2, 3, '2026-01-21 09:15:00', 139);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (4, 1, 1, '2026-01-20 18:00:00', 228);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (5, 1, 2, '2026-01-20 18:05:00', 238);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (6, 2, 3, '2026-01-21 09:15:00', 139);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (7, 1, 5, '2026-12-16 02:01:01.423484', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (9, 1, 1, '2026-12-16 02:01:25.463266', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (8, 1, 5, '2026-12-16 02:01:07.627495', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (10, 1, 1, '2026-12-16 14:54:25.973949', 180);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (11, 2, 7, '2026-12-16 13:57:12.259686', 200);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (12, 6, 2, '2026-12-16 16:08:06.593478', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (13, 2, 1, '2026-12-16 16:31:18.709349', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (14, 2, 2, '2026-12-16 16:32:05.258215', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (15, 2, 1, '2026-12-16 16:32:06.39548', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (16, 2, 3, '2026-12-16 16:32:07.347224', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (17, 2, 4, '2026-12-16 16:32:08.118545', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (18, 2, 5, '2026-12-16 16:32:09.071094', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (19, 2, 6, '2026-12-16 16:32:09.999662', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (20, 2, 7, '2026-12-16 16:32:13.515165', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (21, 1, 9, '2026-12-17 01:37:13.791041', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (22, 1, 9, '2026-12-17 15:01:44.701524', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (23, 1, 1, '2026-12-17 16:22:49.802922', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (24, 1, 1, '2026-12-17 16:23:34.315939', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (25, 1, 2, '2026-12-17 16:23:36.913617', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (26, 2, 9, '2026-12-17 16:27:18.626957', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (27, 2, 3, '2026-12-17 16:27:33.656057', 0);
INSERT INTO public.listening (listening_id, user_id, track_id, started_at, seconds_played) OVERRIDING SYSTEM VALUE VALUES (28, 1, 11, '2026-12-17 18:41:34.216208', 0);


--
-- TOC entry 5354 (class 0 OID 19190)
-- Dependencies: 252
-- Data for Name: lyric; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.lyric (lyric_id, track_id, text) OVERRIDING SYSTEM VALUE VALUES (6, 4, 'We sail through endless skies, stars shine like eyes...');
INSERT INTO public.lyric (lyric_id, track_id, text) OVERRIDING SYSTEM VALUE VALUES (4, 1, 'It''s hard to say, it''s hard to say...');
INSERT INTO public.lyric (lyric_id, track_id, text) OVERRIDING SYSTEM VALUE VALUES (5, 2, 'When you were here before, couldn''t look you in the eye....');
INSERT INTO public.lyric (lyric_id, track_id, text) OVERRIDING SYSTEM VALUE VALUES (10, 11, 'Прохладная осень, лёгкий шелест дубин
Стучат молоточки по клавишам спин
Эта песня простая, её ноты просты...');


--
-- TOC entry 5364 (class 0 OID 19366)
-- Dependencies: 262
-- Data for Name: moderation_decision; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.moderation_decision (decision_id, track_id, moderator_id, decision, reason, decided_at) OVERRIDING SYSTEM VALUE VALUES (1, 1, 3, 'Одобрен', NULL, '2026-12-03 01:23:26.597583');
INSERT INTO public.moderation_decision (decision_id, track_id, moderator_id, decision, reason, decided_at) OVERRIDING SYSTEM VALUE VALUES (2, 2, 3, 'Одобрен', NULL, '2026-12-03 01:23:26.597583');
INSERT INTO public.moderation_decision (decision_id, track_id, moderator_id, decision, reason, decided_at) OVERRIDING SYSTEM VALUE VALUES (3, 1, 3, 'Одобрен', NULL, '2026-12-03 01:23:30.343212');
INSERT INTO public.moderation_decision (decision_id, track_id, moderator_id, decision, reason, decided_at) OVERRIDING SYSTEM VALUE VALUES (4, 2, 3, 'Одобрен', NULL, '2026-12-03 01:23:30.343212');
INSERT INTO public.moderation_decision (decision_id, track_id, moderator_id, decision, reason, decided_at) OVERRIDING SYSTEM VALUE VALUES (5, 6, 3, 'Одобрен', NULL, '2026-12-16 15:56:43.612138');
INSERT INTO public.moderation_decision (decision_id, track_id, moderator_id, decision, reason, decided_at) OVERRIDING SYSTEM VALUE VALUES (6, 2, 3, 'Одобрен', NULL, '2026-12-17 17:17:02.643219');
INSERT INTO public.moderation_decision (decision_id, track_id, moderator_id, decision, reason, decided_at) OVERRIDING SYSTEM VALUE VALUES (7, 10, 3, 'Отклонён', 'Не может быть такого трека', '2026-12-17 18:28:43.239617');
INSERT INTO public.moderation_decision (decision_id, track_id, moderator_id, decision, reason, decided_at) OVERRIDING SYSTEM VALUE VALUES (8, 11, 3, 'Одобрен', NULL, '2026-12-17 18:41:03.216665');
INSERT INTO public.moderation_decision (decision_id, track_id, moderator_id, decision, reason, decided_at) OVERRIDING SYSTEM VALUE VALUES (9, 12, 3, 'Одобрен', NULL, '2026-12-17 19:26:49.309686');


--
-- TOC entry 5337 (class 0 OID 18955)
-- Dependencies: 235
-- Data for Name: payment; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.payment (payment_id, user_id, subscription_id, amount, paid_at, external_id) OVERRIDING SYSTEM VALUE VALUES (1, 1, 1, 299.00, '2026-01-10 10:04:55', 'pay_001');
INSERT INTO public.payment (payment_id, user_id, subscription_id, amount, paid_at, external_id) OVERRIDING SYSTEM VALUE VALUES (2, 2, 2, 199.00, '2026-01-12 11:59:50', 'pay_002');


--
-- TOC entry 5348 (class 0 OID 19077)
-- Dependencies: 246
-- Data for Name: person; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (1, 'Ethan Kath');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (2, 'Alice Glass');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (3, 'Scott Arceneaux Jr.');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (4, 'Aristos Petrou');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (5, 'Thom Yorke');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (6, 'Jonny Greenwood');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (7, 'Colin Greenwood');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (8, 'Ed O''Brien');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (9, 'Philip Selway');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (10, 'Albert Hammond');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (11, 'Mike Hazlewood');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (12, 'Rick Smith');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (13, 'Karl Hyde');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (14, 'Darren Emerson');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (15, 'William Pulliam');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (16, 'Al Tanner');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (17, 'Eric Dingus');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (18, 'Elmo Kennedy O''Connor');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (19, 'Tony Iommi');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (20, 'Geezer Butler');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (21, 'Bill Ward');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (22, 'Ozzy Osbourne');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (23, 'Chris Cornell');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (24, 'David Bowie');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (25, 'Rodrigo Amarante');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (26, 'Вячеслав Карелин');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (27, 'Brian Burton');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (28, 'Gian Franco Reverberi');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (29, 'Gian Piero Reverberi');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (30, 'Thomas Callaway');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (31, 'Billy Idol');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (32, 'Steve Stevens');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (33, 'RXLLIN');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (34, 'Neil Halstead');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (35, 'Роман Неумоев');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (36, 'Андрей Дегтярёв');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (37, 'Ethan Kath');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (38, 'Alice Glass');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (39, 'Scott Arceneaux Jr.');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (40, 'Aristos Petrou');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (41, 'Thom Yorke');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (42, 'Jonny Greenwood');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (43, 'Colin Greenwood');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (44, 'Ed O''Brien');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (45, 'Philip Selway');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (46, 'Albert Hammond');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (47, 'Mike Hazlewood');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (48, 'Rick Smith');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (49, 'Karl Hyde');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (50, 'Darren Emerson');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (51, 'William Pulliam');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (52, 'Al Tanner');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (53, 'Eric Dingus');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (54, 'Elmo Kennedy O''Connor');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (55, 'Tony Iommi');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (56, 'Geezer Butler');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (57, 'Bill Ward');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (58, 'Ozzy Osbourne');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (59, 'Chris Cornell');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (60, 'David Bowie');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (61, 'Rodrigo Amarante');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (62, 'Вячеслав Карелин');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (63, 'Brian Burton');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (64, 'Gian Franco Reverberi');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (65, 'Gian Piero Reverberi');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (66, 'Thomas Callaway');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (67, 'Billy Idol');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (68, 'Steve Stevens');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (69, 'RXLLIN');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (70, 'Neil Halstead');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (71, 'Роман Неумоев');
INSERT INTO public.person (person_id, name) OVERRIDING SYSTEM VALUE VALUES (72, 'Андрей Дегтярёв');


--
-- TOC entry 5356 (class 0 OID 19214)
-- Dependencies: 254
-- Data for Name: playlist; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.playlist (playlist_id, title, image_id, description, kind, created_by, is_blocked, is_private, album, compilation, main_artist_id, release_date, created_at, updated_at) OVERRIDING SYSTEM VALUE VALUES (2, 'Pablo Honey', NULL, 'Студийный альбом Radiohead', 'Редакционный', 4, false, false, true, false, 2, '1993-02-22', '2026-12-03 01:19:43.631166', '2026-12-03 01:19:43.631166');
INSERT INTO public.playlist (playlist_id, title, image_id, description, kind, created_by, is_blocked, is_private, album, compilation, main_artist_id, release_date, created_at, updated_at) OVERRIDING SYSTEM VALUE VALUES (3, 'for making soap', NULL, NULL, 'Пользовательский', 1, true, false, false, false, NULL, NULL, '2026-12-16 16:10:42.342639', '2026-12-17 01:50:14.33112');
INSERT INTO public.playlist (playlist_id, title, image_id, description, kind, created_by, is_blocked, is_private, album, compilation, main_artist_id, release_date, created_at, updated_at) OVERRIDING SYSTEM VALUE VALUES (1, 'Для мыловарения', 5, 'Пока топится жир', 'Пользовательский', 1, false, false, false, false, NULL, NULL, '2026-12-03 01:19:43.631166', '2026-12-17 02:00:20.397011');
INSERT INTO public.playlist (playlist_id, title, image_id, description, kind, created_by, is_blocked, is_private, album, compilation, main_artist_id, release_date, created_at, updated_at) OVERRIDING SYSTEM VALUE VALUES (4, 'а', NULL, NULL, 'Пользовательский', 1, true, false, false, false, NULL, NULL, '2026-12-17 15:59:36.805389', '2026-12-17 15:59:36.805389');


--
-- TOC entry 5357 (class 0 OID 19256)
-- Dependencies: 255
-- Data for Name: playlist_track; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.playlist_track (playlist_id, track_id, "position", added_at) VALUES (1, 1, 1, '2026-12-03 01:20:03.353957');
INSERT INTO public.playlist_track (playlist_id, track_id, "position", added_at) VALUES (1, 3, 2, '2026-12-03 01:20:03.353957');
INSERT INTO public.playlist_track (playlist_id, track_id, "position", added_at) VALUES (2, 2, 1, '2026-12-03 01:20:03.353957');
INSERT INTO public.playlist_track (playlist_id, track_id, "position", added_at) VALUES (1, 7, 3, '2026-12-16 15:55:19.85293');


--
-- TOC entry 5339 (class 0 OID 18982)
-- Dependencies: 237
-- Data for Name: refund; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.refund (refund_id, payment_id, amount, reason, refunded_at, external_id) OVERRIDING SYSTEM VALUE VALUES (1, 2, 50.00, 'Частичный возврат при отмене', '2026-01-20 15:05:00', 'ref_001');
INSERT INTO public.refund (refund_id, payment_id, amount, reason, refunded_at, external_id) OVERRIDING SYSTEM VALUE VALUES (3, 2, 149.00, 'Полный возврат по обращению слушателя', '2026-12-16 16:00:09.881219', 'ref_full_002');


--
-- TOC entry 5322 (class 0 OID 18831)
-- Dependencies: 220
-- Data for Name: role; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.role (role_id, name) OVERRIDING SYSTEM VALUE VALUES (1, 'Слушатель');
INSERT INTO public.role (role_id, name) OVERRIDING SYSTEM VALUE VALUES (2, 'Представитель исполнителя');
INSERT INTO public.role (role_id, name) OVERRIDING SYSTEM VALUE VALUES (3, 'Модератор');
INSERT INTO public.role (role_id, name) OVERRIDING SYSTEM VALUE VALUES (4, 'Редактор');
INSERT INTO public.role (role_id, name) OVERRIDING SYSTEM VALUE VALUES (5, 'Администратор');


--
-- TOC entry 5335 (class 0 OID 18932)
-- Dependencies: 233
-- Data for Name: subscription; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.subscription (subscription_id, user_id, plan_id, started_at, expires_at, cancelled_at) OVERRIDING SYSTEM VALUE VALUES (1, 1, 2, '2026-12-15 15:51:32.790748', '2027-01-15 15:51:32.790748', NULL);
INSERT INTO public.subscription (subscription_id, user_id, plan_id, started_at, expires_at, cancelled_at) OVERRIDING SYSTEM VALUE VALUES (2, 2, 1, '2026-12-14 15:58:33.551415', '2027-01-13 15:58:33.551415', '2026-12-16 16:00:23.567158');
INSERT INTO public.subscription (subscription_id, user_id, plan_id, started_at, expires_at, cancelled_at) OVERRIDING SYSTEM VALUE VALUES (4, 7, 2, '2026-12-17 18:49:13', '2027-12-17 18:49:18', NULL);


--
-- TOC entry 5330 (class 0 OID 18875)
-- Dependencies: 228
-- Data for Name: subscription_plan; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.subscription_plan (plan_id, name, price, period_days) OVERRIDING SYSTEM VALUE VALUES (1, 'Базовый', 199.00, 30);
INSERT INTO public.subscription_plan (plan_id, name, price, period_days) OVERRIDING SYSTEM VALUE VALUES (2, 'Премиум', 299.00, 30);
INSERT INTO public.subscription_plan (plan_id, name, price, period_days) OVERRIDING SYSTEM VALUE VALUES (3, 'Годовой максимум', 2490.00, 365);


--
-- TOC entry 5350 (class 0 OID 19094)
-- Dependencies: 248
-- Data for Name: track; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.track (track_id, title, main_artist_id, audio_url, duration_sec, image_id, age_rating_id, genre_id, label_id, phonogram_source, status, proposed_by, created_at, published_at) OVERRIDING SYSTEM VALUE VALUES (3, 'HDMI', 3, 'https://examplee.com', 139, NULL, 5, 2, 6, 'TeamSESH', 'Опубликован', 2, '2026-12-03 01:17:27.706122', '2026-01-18');
INSERT INTO public.track (track_id, title, main_artist_id, audio_url, duration_sec, image_id, age_rating_id, genre_id, label_id, phonogram_source, status, proposed_by, created_at, published_at) OVERRIDING SYSTEM VALUE VALUES (4, 'Planet Caravan (Remastered 2009)', 4, 'https://exampleee.com', 168, NULL, 3, 6, 3, 'Vertigo', 'Опубликован', 2, '2026-12-03 01:17:27.706122', '2026-01-19');
INSERT INTO public.track (track_id, title, main_artist_id, audio_url, duration_sec, image_id, age_rating_id, genre_id, label_id, phonogram_source, status, proposed_by, created_at, published_at) OVERRIDING SYSTEM VALUE VALUES (5, 'Heroes', 5, 'https://example.com', 371, NULL, 2, 8, 9, 'RCA Records', 'Опубликован', 2, '2026-12-03 01:17:27.706122', '2026-01-20');
INSERT INTO public.track (track_id, title, main_artist_id, audio_url, duration_sec, image_id, age_rating_id, genre_id, label_id, phonogram_source, status, proposed_by, created_at, published_at) OVERRIDING SYSTEM VALUE VALUES (7, 'Not In Love', 1, 'https://example.com/not_in_love.mp3', 200, NULL, 4, 1, 1, 'Polydor Records', 'Опубликован', 2, '2026-12-16 15:53:08.363205', '2026-12-16');
INSERT INTO public.track (track_id, title, main_artist_id, audio_url, duration_sec, image_id, age_rating_id, genre_id, label_id, phonogram_source, status, proposed_by, created_at, published_at) OVERRIDING SYSTEM VALUE VALUES (6, 'Духовная нищанка', 6, 'https://exampleeee.com', 210, NULL, 5, 13, 11, 'Антихайп', 'Опубликован', 2, '2026-12-03 01:17:27.706122', '2026-12-16');
INSERT INTO public.track (track_id, title, main_artist_id, audio_url, duration_sec, image_id, age_rating_id, genre_id, label_id, phonogram_source, status, proposed_by, created_at, published_at) OVERRIDING SYSTEM VALUE VALUES (8, 'Новый сингл (на модерации)', 1, 'https://example.com/new_single.mp3', 195, NULL, 4, 1, 1, 'Polydor Records', 'Снят', 2, '2026-12-16 16:13:11.82446', '2026-12-16');
INSERT INTO public.track (track_id, title, main_artist_id, audio_url, duration_sec, image_id, age_rating_id, genre_id, label_id, phonogram_source, status, proposed_by, created_at, published_at) OVERRIDING SYSTEM VALUE VALUES (1, 'Celestica', 1, 'https://example.com', 186, 1, 4, 1, 1, 'Polydor Records', 'Опубликован', 2, '2026-12-03 01:17:27.706122', '2026-01-15');
INSERT INTO public.track (track_id, title, main_artist_id, audio_url, duration_sec, image_id, age_rating_id, genre_id, label_id, phonogram_source, status, proposed_by, created_at, published_at) OVERRIDING SYSTEM VALUE VALUES (2, 'Creep', 2, 'https://example.com', 238, NULL, 4, 3, 3, 'Parlophone', 'Опубликован', 2, '2026-12-03 01:17:27.706122', '2026-01-16');
INSERT INTO public.track (track_id, title, main_artist_id, audio_url, duration_sec, image_id, age_rating_id, genre_id, label_id, phonogram_source, status, proposed_by, created_at, published_at) OVERRIDING SYSTEM VALUE VALUES (10, 'ploho', 2, 'http://127.0.0.1:5000/static/audio/файл.mp3', 1, NULL, 1, 13, 3, NULL, 'Отклонён', 2, '2026-12-17 18:15:46.334175', NULL);
INSERT INTO public.track (track_id, title, main_artist_id, audio_url, duration_sec, image_id, age_rating_id, genre_id, label_id, phonogram_source, status, proposed_by, created_at, published_at) OVERRIDING SYSTEM VALUE VALUES (11, 'По краю острова', 9, 'http://127.0.0.1:5000/static/audio/файл.mp3', 221, 8, 1, 15, 8, NULL, 'Опубликован', 2, '2026-12-17 18:40:13.073313', '2026-12-17');
INSERT INTO public.track (track_id, title, main_artist_id, audio_url, duration_sec, image_id, age_rating_id, genre_id, label_id, phonogram_source, status, proposed_by, created_at, published_at) OVERRIDING SYSTEM VALUE VALUES (13, 'All I Need', 2, 'http://127.0.0.1:5000/static/audio/файл.mp3', 289, 10, 3, 3, 3, 'LLLP, XL', 'На модерации', 2, '2026-12-17 19:22:59.283309', NULL);
INSERT INTO public.track (track_id, title, main_artist_id, audio_url, duration_sec, image_id, age_rating_id, genre_id, label_id, phonogram_source, status, proposed_by, created_at, published_at) OVERRIDING SYSTEM VALUE VALUES (14, 'Street Spirit', 2, 'http://127.0.0.1:5000/static/audio/файл.mp3', 323, NULL, 1, 3, NULL, NULL, 'На модерации', 2, '2026-12-17 19:24:01.428757', NULL);
INSERT INTO public.track (track_id, title, main_artist_id, audio_url, duration_sec, image_id, age_rating_id, genre_id, label_id, phonogram_source, status, proposed_by, created_at, published_at) OVERRIDING SYSTEM VALUE VALUES (9, 'Sunrise (0+)', 1, 'https://example.com/sunrise.mp3', 180, NULL, 1, 1, 1, 'Polydor Records', 'Опубликован', 2, '2026-12-17 01:20:02.734403', '2026-12-17');
INSERT INTO public.track (track_id, title, main_artist_id, audio_url, duration_sec, image_id, age_rating_id, genre_id, label_id, phonogram_source, status, proposed_by, created_at, published_at) OVERRIDING SYSTEM VALUE VALUES (12, 'Город устал', 9, 'http://127.0.0.1:5000/static/audio/файл.mp3', 267, 9, 4, 15, 17, 'SPRL', 'Опубликован', 2, '2026-12-17 19:18:26.349533', '2026-12-17');


--
-- TOC entry 5351 (class 0 OID 19146)
-- Dependencies: 249
-- Data for Name: track_featured_artist; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.track_featured_artist (track_id, artist_id, "position") VALUES (10, 8, 1);
INSERT INTO public.track_featured_artist (track_id, artist_id, "position") VALUES (11, 8, 1);


--
-- TOC entry 5352 (class 0 OID 19171)
-- Dependencies: 250
-- Data for Name: track_person; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.track_person (track_id, person_id, role) VALUES (12, 35, 'Автор музыки');
INSERT INTO public.track_person (track_id, person_id, role) VALUES (12, 26, 'Автор текста');
INSERT INTO public.track_person (track_id, person_id, role) VALUES (12, 36, 'Автор музыки');
INSERT INTO public.track_person (track_id, person_id, role) VALUES (13, 5, 'Автор музыки');
INSERT INTO public.track_person (track_id, person_id, role) VALUES (13, 6, 'Автор музыки');
INSERT INTO public.track_person (track_id, person_id, role) VALUES (13, 41, 'Автор текста');
INSERT INTO public.track_person (track_id, person_id, role) VALUES (13, 27, 'Автор текста');
INSERT INTO public.track_person (track_id, person_id, role) VALUES (13, 40, 'Автор музыки');


--
-- TOC entry 5333 (class 0 OID 18914)
-- Dependencies: 231
-- Data for Name: user_role; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.user_role (user_id, role_id) VALUES (1, 1);
INSERT INTO public.user_role (user_id, role_id) VALUES (2, 1);
INSERT INTO public.user_role (user_id, role_id) VALUES (2, 2);
INSERT INTO public.user_role (user_id, role_id) VALUES (3, 3);
INSERT INTO public.user_role (user_id, role_id) VALUES (4, 4);
INSERT INTO public.user_role (user_id, role_id) VALUES (4, 5);
INSERT INTO public.user_role (user_id, role_id) VALUES (6, 1);
INSERT INTO public.user_role (user_id, role_id) VALUES (7, 1);
INSERT INTO public.user_role (user_id, role_id) VALUES (4, 3);
INSERT INTO public.user_role (user_id, role_id) VALUES (7, 4);


--
-- TOC entry 5373 (class 0 OID 0)
-- Dependencies: 263
-- Name: action_log_log_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.action_log_log_id_seq', 29, true);


--
-- TOC entry 5374 (class 0 OID 0)
-- Dependencies: 223
-- Name: age_rating_age_rating_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.age_rating_age_rating_id_seq', 7, true);


--
-- TOC entry 5375 (class 0 OID 0)
-- Dependencies: 229
-- Name: app_user_user_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.app_user_user_id_seq', 7, true);


--
-- TOC entry 5376 (class 0 OID 0)
-- Dependencies: 240
-- Name: artist_artist_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.artist_artist_id_seq', 9, true);


--
-- TOC entry 5377 (class 0 OID 0)
-- Dependencies: 243
-- Name: artist_user_count_artist_user_count_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.artist_user_count_artist_user_count_id_seq', 4, true);


--
-- TOC entry 5378 (class 0 OID 0)
-- Dependencies: 221
-- Name: genre_genre_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.genre_genre_id_seq', 16, true);


--
-- TOC entry 5379 (class 0 OID 0)
-- Dependencies: 238
-- Name: image_image_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.image_image_id_seq', 10, true);


--
-- TOC entry 5380 (class 0 OID 0)
-- Dependencies: 225
-- Name: label_label_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.label_label_id_seq', 19, true);


--
-- TOC entry 5381 (class 0 OID 0)
-- Dependencies: 258
-- Name: listening_listening_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.listening_listening_id_seq', 28, true);


--
-- TOC entry 5382 (class 0 OID 0)
-- Dependencies: 251
-- Name: lyric_lyric_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.lyric_lyric_id_seq', 10, true);


--
-- TOC entry 5383 (class 0 OID 0)
-- Dependencies: 261
-- Name: moderation_decision_decision_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.moderation_decision_decision_id_seq', 9, true);


--
-- TOC entry 5384 (class 0 OID 0)
-- Dependencies: 234
-- Name: payment_payment_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.payment_payment_id_seq', 3, true);


--
-- TOC entry 5385 (class 0 OID 0)
-- Dependencies: 245
-- Name: person_person_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.person_person_id_seq', 72, true);


--
-- TOC entry 5386 (class 0 OID 0)
-- Dependencies: 253
-- Name: playlist_playlist_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.playlist_playlist_id_seq', 4, true);


--
-- TOC entry 5387 (class 0 OID 0)
-- Dependencies: 236
-- Name: refund_refund_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.refund_refund_id_seq', 3, true);


--
-- TOC entry 5388 (class 0 OID 0)
-- Dependencies: 219
-- Name: role_role_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.role_role_id_seq', 10, true);


--
-- TOC entry 5389 (class 0 OID 0)
-- Dependencies: 227
-- Name: subscription_plan_plan_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.subscription_plan_plan_id_seq', 5, true);


--
-- TOC entry 5390 (class 0 OID 0)
-- Dependencies: 232
-- Name: subscription_subscription_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.subscription_subscription_id_seq', 4, true);


--
-- TOC entry 5391 (class 0 OID 0)
-- Dependencies: 247
-- Name: track_track_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.track_track_id_seq', 14, true);


--
-- TOC entry 5130 (class 2606 OID 19402)
-- Name: action_log action_log_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.action_log
    ADD CONSTRAINT action_log_pkey PRIMARY KEY (log_id);


--
-- TOC entry 5048 (class 2606 OID 18861)
-- Name: age_rating age_rating_code_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.age_rating
    ADD CONSTRAINT age_rating_code_key UNIQUE (code);


--
-- TOC entry 5050 (class 2606 OID 18863)
-- Name: age_rating age_rating_min_age_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.age_rating
    ADD CONSTRAINT age_rating_min_age_key UNIQUE (min_age);


--
-- TOC entry 5052 (class 2606 OID 18859)
-- Name: age_rating age_rating_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.age_rating
    ADD CONSTRAINT age_rating_pkey PRIMARY KEY (age_rating_id);


--
-- TOC entry 5062 (class 2606 OID 18911)
-- Name: app_user app_user_email_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.app_user
    ADD CONSTRAINT app_user_email_key UNIQUE (email);


--
-- TOC entry 5064 (class 2606 OID 18913)
-- Name: app_user app_user_nickname_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.app_user
    ADD CONSTRAINT app_user_nickname_key UNIQUE (nickname);


--
-- TOC entry 5066 (class 2606 OID 18909)
-- Name: app_user app_user_phone_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.app_user
    ADD CONSTRAINT app_user_phone_key UNIQUE (phone);


--
-- TOC entry 5068 (class 2606 OID 18907)
-- Name: app_user app_user_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.app_user
    ADD CONSTRAINT app_user_pkey PRIMARY KEY (user_id);


--
-- TOC entry 5088 (class 2606 OID 19033)
-- Name: artist artist_image_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.artist
    ADD CONSTRAINT artist_image_id_key UNIQUE (image_id);


--
-- TOC entry 5090 (class 2606 OID 19031)
-- Name: artist artist_name_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.artist
    ADD CONSTRAINT artist_name_key UNIQUE (name);


--
-- TOC entry 5092 (class 2606 OID 19029)
-- Name: artist artist_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.artist
    ADD CONSTRAINT artist_pkey PRIMARY KEY (artist_id);


--
-- TOC entry 5094 (class 2606 OID 19045)
-- Name: artist_representative artist_representative_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.artist_representative
    ADD CONSTRAINT artist_representative_pkey PRIMARY KEY (user_id, artist_id);


--
-- TOC entry 5096 (class 2606 OID 19070)
-- Name: artist_user_count artist_user_count_artist_id_period_month_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.artist_user_count
    ADD CONSTRAINT artist_user_count_artist_id_period_month_key UNIQUE (artist_id, period_month);


--
-- TOC entry 5098 (class 2606 OID 19068)
-- Name: artist_user_count artist_user_count_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.artist_user_count
    ADD CONSTRAINT artist_user_count_pkey PRIMARY KEY (artist_user_count_id);


--
-- TOC entry 5124 (class 2606 OID 19352)
-- Name: chart_entry chart_entry_period_month_position_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chart_entry
    ADD CONSTRAINT chart_entry_period_month_position_key UNIQUE (period_month, "position");


--
-- TOC entry 5126 (class 2606 OID 19350)
-- Name: chart_entry chart_entry_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chart_entry
    ADD CONSTRAINT chart_entry_pkey PRIMARY KEY (period_month, track_id);


--
-- TOC entry 5120 (class 2606 OID 19306)
-- Name: favorite_playlist favorite_playlist_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.favorite_playlist
    ADD CONSTRAINT favorite_playlist_pkey PRIMARY KEY (user_id, playlist_id);


--
-- TOC entry 5118 (class 2606 OID 19287)
-- Name: favorite_track favorite_track_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.favorite_track
    ADD CONSTRAINT favorite_track_pkey PRIMARY KEY (user_id, track_id);


--
-- TOC entry 5044 (class 2606 OID 18849)
-- Name: genre genre_name_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.genre
    ADD CONSTRAINT genre_name_key UNIQUE (name);


--
-- TOC entry 5046 (class 2606 OID 18847)
-- Name: genre genre_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.genre
    ADD CONSTRAINT genre_pkey PRIMARY KEY (genre_id);


--
-- TOC entry 5084 (class 2606 OID 19012)
-- Name: image image_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.image
    ADD CONSTRAINT image_pkey PRIMARY KEY (image_id);


--
-- TOC entry 5086 (class 2606 OID 19014)
-- Name: image image_url_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.image
    ADD CONSTRAINT image_url_key UNIQUE (url);


--
-- TOC entry 5054 (class 2606 OID 18873)
-- Name: label label_name_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.label
    ADD CONSTRAINT label_name_key UNIQUE (name);


--
-- TOC entry 5056 (class 2606 OID 18871)
-- Name: label label_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.label
    ADD CONSTRAINT label_pkey PRIMARY KEY (label_id);


--
-- TOC entry 5122 (class 2606 OID 19329)
-- Name: listening listening_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.listening
    ADD CONSTRAINT listening_pkey PRIMARY KEY (listening_id);


--
-- TOC entry 5108 (class 2606 OID 19199)
-- Name: lyric lyric_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.lyric
    ADD CONSTRAINT lyric_pkey PRIMARY KEY (lyric_id);


--
-- TOC entry 5110 (class 2606 OID 19201)
-- Name: lyric lyric_track_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.lyric
    ADD CONSTRAINT lyric_track_id_key UNIQUE (track_id);


--
-- TOC entry 5128 (class 2606 OID 19379)
-- Name: moderation_decision moderation_decision_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_decision
    ADD CONSTRAINT moderation_decision_pkey PRIMARY KEY (decision_id);


--
-- TOC entry 5074 (class 2606 OID 18970)
-- Name: payment payment_external_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payment
    ADD CONSTRAINT payment_external_id_key UNIQUE (external_id);


--
-- TOC entry 5076 (class 2606 OID 18966)
-- Name: payment payment_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payment
    ADD CONSTRAINT payment_pkey PRIMARY KEY (payment_id);


--
-- TOC entry 5078 (class 2606 OID 18968)
-- Name: payment payment_subscription_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payment
    ADD CONSTRAINT payment_subscription_id_key UNIQUE (subscription_id);


--
-- TOC entry 5100 (class 2606 OID 19083)
-- Name: person person_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.person
    ADD CONSTRAINT person_pkey PRIMARY KEY (person_id);


--
-- TOC entry 5112 (class 2606 OID 19240)
-- Name: playlist playlist_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.playlist
    ADD CONSTRAINT playlist_pkey PRIMARY KEY (playlist_id);


--
-- TOC entry 5114 (class 2606 OID 19266)
-- Name: playlist_track playlist_track_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.playlist_track
    ADD CONSTRAINT playlist_track_pkey PRIMARY KEY (playlist_id, track_id);


--
-- TOC entry 5116 (class 2606 OID 19268)
-- Name: playlist_track playlist_track_playlist_id_position_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.playlist_track
    ADD CONSTRAINT playlist_track_playlist_id_position_key UNIQUE (playlist_id, "position");


--
-- TOC entry 5080 (class 2606 OID 18994)
-- Name: refund refund_external_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.refund
    ADD CONSTRAINT refund_external_id_key UNIQUE (external_id);


--
-- TOC entry 5082 (class 2606 OID 18992)
-- Name: refund refund_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.refund
    ADD CONSTRAINT refund_pkey PRIMARY KEY (refund_id);


--
-- TOC entry 5040 (class 2606 OID 18839)
-- Name: role role_name_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.role
    ADD CONSTRAINT role_name_key UNIQUE (name);


--
-- TOC entry 5042 (class 2606 OID 18837)
-- Name: role role_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.role
    ADD CONSTRAINT role_pkey PRIMARY KEY (role_id);


--
-- TOC entry 5072 (class 2606 OID 18943)
-- Name: subscription subscription_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.subscription
    ADD CONSTRAINT subscription_pkey PRIMARY KEY (subscription_id);


--
-- TOC entry 5058 (class 2606 OID 18887)
-- Name: subscription_plan subscription_plan_name_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.subscription_plan
    ADD CONSTRAINT subscription_plan_name_key UNIQUE (name);


--
-- TOC entry 5060 (class 2606 OID 18885)
-- Name: subscription_plan subscription_plan_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.subscription_plan
    ADD CONSTRAINT subscription_plan_pkey PRIMARY KEY (plan_id);


--
-- TOC entry 5104 (class 2606 OID 19154)
-- Name: track_featured_artist track_featured_artist_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.track_featured_artist
    ADD CONSTRAINT track_featured_artist_pkey PRIMARY KEY (track_id, artist_id);


--
-- TOC entry 5106 (class 2606 OID 19178)
-- Name: track_person track_person_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.track_person
    ADD CONSTRAINT track_person_pkey PRIMARY KEY (track_id, person_id, role);


--
-- TOC entry 5102 (class 2606 OID 19115)
-- Name: track track_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.track
    ADD CONSTRAINT track_pkey PRIMARY KEY (track_id);


--
-- TOC entry 5070 (class 2606 OID 18920)
-- Name: user_role user_role_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_role
    ADD CONSTRAINT user_role_pkey PRIMARY KEY (user_id, role_id);


--
-- TOC entry 5172 (class 2620 OID 19415)
-- Name: playlist_track trg_check_album_immutable; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_check_album_immutable BEFORE DELETE OR UPDATE ON public.playlist_track FOR EACH ROW EXECUTE FUNCTION public.check_album_immutable();


--
-- TOC entry 5173 (class 2620 OID 19417)
-- Name: favorite_playlist trg_check_private_or_blocked; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_check_private_or_blocked BEFORE INSERT ON public.favorite_playlist FOR EACH ROW EXECUTE FUNCTION public.check_private_or_blocked();


--
-- TOC entry 5170 (class 2620 OID 19409)
-- Name: refund trg_check_refund_amount; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_check_refund_amount BEFORE INSERT OR UPDATE OF payment_id, amount ON public.refund FOR EACH ROW EXECUTE FUNCTION public.check_refund_amount();


--
-- TOC entry 5169 (class 2620 OID 19411)
-- Name: subscription trg_check_subscription_overlap; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_check_subscription_overlap BEFORE INSERT OR UPDATE OF user_id, started_at, expires_at, cancelled_at ON public.subscription FOR EACH ROW EXECUTE FUNCTION public.check_subscription_overlap();


--
-- TOC entry 5171 (class 2620 OID 19413)
-- Name: track trg_check_track_representative; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_check_track_representative BEFORE INSERT OR UPDATE OF proposed_by, main_artist_id ON public.track FOR EACH ROW EXECUTE FUNCTION public.check_track_representative();


--
-- TOC entry 5168 (class 2606 OID 19403)
-- Name: action_log action_log_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.action_log
    ADD CONSTRAINT action_log_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.app_user(user_id);


--
-- TOC entry 5139 (class 2606 OID 19034)
-- Name: artist artist_image_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.artist
    ADD CONSTRAINT artist_image_id_fkey FOREIGN KEY (image_id) REFERENCES public.image(image_id) ON DELETE SET NULL;


--
-- TOC entry 5140 (class 2606 OID 19051)
-- Name: artist_representative artist_representative_artist_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.artist_representative
    ADD CONSTRAINT artist_representative_artist_id_fkey FOREIGN KEY (artist_id) REFERENCES public.artist(artist_id);


--
-- TOC entry 5141 (class 2606 OID 19046)
-- Name: artist_representative artist_representative_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.artist_representative
    ADD CONSTRAINT artist_representative_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.app_user(user_id);


--
-- TOC entry 5142 (class 2606 OID 19071)
-- Name: artist_user_count artist_user_count_artist_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.artist_user_count
    ADD CONSTRAINT artist_user_count_artist_id_fkey FOREIGN KEY (artist_id) REFERENCES public.artist(artist_id) ON DELETE CASCADE;


--
-- TOC entry 5165 (class 2606 OID 19353)
-- Name: chart_entry chart_entry_track_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chart_entry
    ADD CONSTRAINT chart_entry_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track(track_id) ON DELETE CASCADE;


--
-- TOC entry 5161 (class 2606 OID 19312)
-- Name: favorite_playlist favorite_playlist_playlist_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.favorite_playlist
    ADD CONSTRAINT favorite_playlist_playlist_id_fkey FOREIGN KEY (playlist_id) REFERENCES public.playlist(playlist_id) ON DELETE CASCADE;


--
-- TOC entry 5162 (class 2606 OID 19307)
-- Name: favorite_playlist favorite_playlist_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.favorite_playlist
    ADD CONSTRAINT favorite_playlist_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.app_user(user_id) ON DELETE CASCADE;


--
-- TOC entry 5159 (class 2606 OID 19293)
-- Name: favorite_track favorite_track_track_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.favorite_track
    ADD CONSTRAINT favorite_track_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track(track_id) ON DELETE CASCADE;


--
-- TOC entry 5160 (class 2606 OID 19288)
-- Name: favorite_track favorite_track_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.favorite_track
    ADD CONSTRAINT favorite_track_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.app_user(user_id) ON DELETE CASCADE;


--
-- TOC entry 5138 (class 2606 OID 19015)
-- Name: image image_uploaded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.image
    ADD CONSTRAINT image_uploaded_by_fkey FOREIGN KEY (uploaded_by) REFERENCES public.app_user(user_id) ON DELETE SET NULL;


--
-- TOC entry 5163 (class 2606 OID 19335)
-- Name: listening listening_track_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.listening
    ADD CONSTRAINT listening_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track(track_id) ON DELETE RESTRICT;


--
-- TOC entry 5164 (class 2606 OID 19330)
-- Name: listening listening_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.listening
    ADD CONSTRAINT listening_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.app_user(user_id) ON DELETE RESTRICT;


--
-- TOC entry 5153 (class 2606 OID 19202)
-- Name: lyric lyric_track_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.lyric
    ADD CONSTRAINT lyric_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track(track_id) ON DELETE CASCADE;


--
-- TOC entry 5166 (class 2606 OID 19385)
-- Name: moderation_decision moderation_decision_moderator_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_decision
    ADD CONSTRAINT moderation_decision_moderator_id_fkey FOREIGN KEY (moderator_id) REFERENCES public.app_user(user_id);


--
-- TOC entry 5167 (class 2606 OID 19380)
-- Name: moderation_decision moderation_decision_track_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.moderation_decision
    ADD CONSTRAINT moderation_decision_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track(track_id);


--
-- TOC entry 5135 (class 2606 OID 18976)
-- Name: payment payment_subscription_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payment
    ADD CONSTRAINT payment_subscription_id_fkey FOREIGN KEY (subscription_id) REFERENCES public.subscription(subscription_id);


--
-- TOC entry 5136 (class 2606 OID 18971)
-- Name: payment payment_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payment
    ADD CONSTRAINT payment_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.app_user(user_id);


--
-- TOC entry 5154 (class 2606 OID 19246)
-- Name: playlist playlist_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.playlist
    ADD CONSTRAINT playlist_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.app_user(user_id);


--
-- TOC entry 5155 (class 2606 OID 19241)
-- Name: playlist playlist_image_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.playlist
    ADD CONSTRAINT playlist_image_id_fkey FOREIGN KEY (image_id) REFERENCES public.image(image_id) ON DELETE SET NULL;


--
-- TOC entry 5156 (class 2606 OID 19251)
-- Name: playlist playlist_main_artist_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.playlist
    ADD CONSTRAINT playlist_main_artist_id_fkey FOREIGN KEY (main_artist_id) REFERENCES public.artist(artist_id);


--
-- TOC entry 5157 (class 2606 OID 19269)
-- Name: playlist_track playlist_track_playlist_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.playlist_track
    ADD CONSTRAINT playlist_track_playlist_id_fkey FOREIGN KEY (playlist_id) REFERENCES public.playlist(playlist_id) ON DELETE CASCADE;


--
-- TOC entry 5158 (class 2606 OID 19274)
-- Name: playlist_track playlist_track_track_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.playlist_track
    ADD CONSTRAINT playlist_track_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track(track_id) ON DELETE CASCADE;


--
-- TOC entry 5137 (class 2606 OID 18995)
-- Name: refund refund_payment_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.refund
    ADD CONSTRAINT refund_payment_id_fkey FOREIGN KEY (payment_id) REFERENCES public.payment(payment_id);


--
-- TOC entry 5133 (class 2606 OID 18949)
-- Name: subscription subscription_plan_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.subscription
    ADD CONSTRAINT subscription_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.subscription_plan(plan_id);


--
-- TOC entry 5134 (class 2606 OID 18944)
-- Name: subscription subscription_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.subscription
    ADD CONSTRAINT subscription_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.app_user(user_id);


--
-- TOC entry 5143 (class 2606 OID 19126)
-- Name: track track_age_rating_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.track
    ADD CONSTRAINT track_age_rating_id_fkey FOREIGN KEY (age_rating_id) REFERENCES public.age_rating(age_rating_id);


--
-- TOC entry 5149 (class 2606 OID 19160)
-- Name: track_featured_artist track_featured_artist_artist_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.track_featured_artist
    ADD CONSTRAINT track_featured_artist_artist_id_fkey FOREIGN KEY (artist_id) REFERENCES public.artist(artist_id);


--
-- TOC entry 5150 (class 2606 OID 19155)
-- Name: track_featured_artist track_featured_artist_track_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.track_featured_artist
    ADD CONSTRAINT track_featured_artist_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track(track_id) ON DELETE CASCADE;


--
-- TOC entry 5144 (class 2606 OID 19131)
-- Name: track track_genre_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.track
    ADD CONSTRAINT track_genre_id_fkey FOREIGN KEY (genre_id) REFERENCES public.genre(genre_id);


--
-- TOC entry 5145 (class 2606 OID 19121)
-- Name: track track_image_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.track
    ADD CONSTRAINT track_image_id_fkey FOREIGN KEY (image_id) REFERENCES public.image(image_id) ON DELETE SET NULL;


--
-- TOC entry 5146 (class 2606 OID 19136)
-- Name: track track_label_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.track
    ADD CONSTRAINT track_label_id_fkey FOREIGN KEY (label_id) REFERENCES public.label(label_id);


--
-- TOC entry 5147 (class 2606 OID 19116)
-- Name: track track_main_artist_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.track
    ADD CONSTRAINT track_main_artist_id_fkey FOREIGN KEY (main_artist_id) REFERENCES public.artist(artist_id);


--
-- TOC entry 5151 (class 2606 OID 19184)
-- Name: track_person track_person_person_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.track_person
    ADD CONSTRAINT track_person_person_id_fkey FOREIGN KEY (person_id) REFERENCES public.person(person_id);


--
-- TOC entry 5152 (class 2606 OID 19179)
-- Name: track_person track_person_track_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.track_person
    ADD CONSTRAINT track_person_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track(track_id) ON DELETE CASCADE;


--
-- TOC entry 5148 (class 2606 OID 19141)
-- Name: track track_proposed_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.track
    ADD CONSTRAINT track_proposed_by_fkey FOREIGN KEY (proposed_by) REFERENCES public.app_user(user_id);


--
-- TOC entry 5131 (class 2606 OID 18926)
-- Name: user_role user_role_role_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_role
    ADD CONSTRAINT user_role_role_id_fkey FOREIGN KEY (role_id) REFERENCES public.role(role_id);


--
-- TOC entry 5132 (class 2606 OID 18921)
-- Name: user_role user_role_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_role
    ADD CONSTRAINT user_role_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.app_user(user_id);


-- Completed on 2026-12-17 20:01:41

--
-- PostgreSQL database dump complete
--

\unrestrict ULSXXmGyjfKl9QklCp81hc28PH7lLqXdTWRDABFwLBnwdmmij72azadX8ZCkbCl

