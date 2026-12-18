--
-- PostgreSQL database dump
--

\restrict EMWQXCat6g6AdAL3HaekiLa2aMrTK8JeoMck8BfrAvRoWOtuBndfHHf7M2YAu2A

-- Dumped from database version 18.6
-- Dumped by pg_dump version 18.6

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
-- Name: public; Type: SCHEMA; Schema: -; Owner: postgres
--

-- *not* creating schema, since initdb creates it


ALTER SCHEMA public OWNER TO postgres;

--
-- Name: SCHEMA public; Type: COMMENT; Schema: -; Owner: postgres
--

COMMENT ON SCHEMA public IS '';


--
-- Name: moderation_result; Type: TYPE; Schema: public; Owner: postgres
--

CREATE TYPE public.moderation_result AS ENUM (
    'Одобрен',
    'Отклонён',
    'Снят'
);


ALTER TYPE public.moderation_result OWNER TO postgres;

--
-- Name: person_role; Type: TYPE; Schema: public; Owner: postgres
--

CREATE TYPE public.person_role AS ENUM (
    'Автор музыки',
    'Автор текста'
);


ALTER TYPE public.person_role OWNER TO postgres;

--
-- Name: playlist_kind; Type: TYPE; Schema: public; Owner: postgres
--

CREATE TYPE public.playlist_kind AS ENUM (
    'Пользовательский',
    'Редакционный'
);


ALTER TYPE public.playlist_kind OWNER TO postgres;

--
-- Name: track_status; Type: TYPE; Schema: public; Owner: postgres
--

CREATE TYPE public.track_status AS ENUM (
    'На модерации',
    'Опубликован',
    'Отклонён',
    'Снят'
);


ALTER TYPE public.track_status OWNER TO postgres;

--
-- Name: check_album_immutable(); Type: FUNCTION; Schema: public; Owner: postgres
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


ALTER FUNCTION public.check_album_immutable() OWNER TO postgres;

--
-- Name: check_private_or_blocked(); Type: FUNCTION; Schema: public; Owner: postgres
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


ALTER FUNCTION public.check_private_or_blocked() OWNER TO postgres;

--
-- Name: check_refund_amount(); Type: FUNCTION; Schema: public; Owner: postgres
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


ALTER FUNCTION public.check_refund_amount() OWNER TO postgres;

--
-- Name: check_subscription_overlap(); Type: FUNCTION; Schema: public; Owner: postgres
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


ALTER FUNCTION public.check_subscription_overlap() OWNER TO postgres;

--
-- Name: check_track_representative(); Type: FUNCTION; Schema: public; Owner: postgres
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


ALTER FUNCTION public.check_track_representative() OWNER TO postgres;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: action_log; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.action_log (
    log_id integer NOT NULL,
    user_id integer NOT NULL,
    action character varying(100) NOT NULL,
    object_type character varying(50) NOT NULL,
    object_id integer NOT NULL,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL
);


ALTER TABLE public.action_log OWNER TO postgres;

--
-- Name: action_log_log_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: age_rating; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.age_rating (
    age_rating_id integer NOT NULL,
    code character varying(10) NOT NULL,
    min_age smallint NOT NULL,
    CONSTRAINT age_rating_min_age_check CHECK ((min_age >= 0))
);


ALTER TABLE public.age_rating OWNER TO postgres;

--
-- Name: age_rating_age_rating_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: app_user; Type: TABLE; Schema: public; Owner: postgres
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


ALTER TABLE public.app_user OWNER TO postgres;

--
-- Name: app_user_user_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: artist; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.artist (
    artist_id integer NOT NULL,
    name character varying(200) NOT NULL,
    short_description character varying(500),
    image_id integer
);


ALTER TABLE public.artist OWNER TO postgres;

--
-- Name: artist_artist_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: artist_representative; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.artist_representative (
    user_id integer NOT NULL,
    artist_id integer NOT NULL
);


ALTER TABLE public.artist_representative OWNER TO postgres;

--
-- Name: artist_user_count; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.artist_user_count (
    artist_user_count_id integer NOT NULL,
    artist_id integer NOT NULL,
    period_month date NOT NULL,
    users_count integer NOT NULL,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT artist_user_count_users_count_check CHECK ((users_count >= 0))
);


ALTER TABLE public.artist_user_count OWNER TO postgres;

--
-- Name: artist_user_count_artist_user_count_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: chart_entry; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.chart_entry (
    period_month date NOT NULL,
    track_id integer NOT NULL,
    "position" smallint NOT NULL,
    plays_count integer NOT NULL,
    CONSTRAINT chart_entry_plays_count_check CHECK ((plays_count >= 0)),
    CONSTRAINT chart_entry_position_check CHECK (("position" > 0))
);


ALTER TABLE public.chart_entry OWNER TO postgres;

--
-- Name: favorite_playlist; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.favorite_playlist (
    user_id integer NOT NULL,
    playlist_id integer NOT NULL,
    added_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL
);


ALTER TABLE public.favorite_playlist OWNER TO postgres;

--
-- Name: favorite_track; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.favorite_track (
    user_id integer NOT NULL,
    track_id integer NOT NULL,
    added_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL
);


ALTER TABLE public.favorite_track OWNER TO postgres;

--
-- Name: genre; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.genre (
    genre_id integer NOT NULL,
    name character varying(100) NOT NULL
);


ALTER TABLE public.genre OWNER TO postgres;

--
-- Name: genre_genre_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: image; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.image (
    image_id integer NOT NULL,
    url character varying(500) NOT NULL,
    uploaded_by integer,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT image_url_abs CHECK ((((url)::text ~~ 'http://%'::text) OR ((url)::text ~~ 'https://%'::text)))
);


ALTER TABLE public.image OWNER TO postgres;

--
-- Name: image_image_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: label; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.label (
    label_id integer NOT NULL,
    name character varying(200) NOT NULL
);


ALTER TABLE public.label OWNER TO postgres;

--
-- Name: label_label_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: listening; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.listening (
    listening_id integer NOT NULL,
    user_id integer NOT NULL,
    track_id integer NOT NULL,
    started_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    seconds_played integer NOT NULL,
    CONSTRAINT listening_seconds_played_check CHECK ((seconds_played >= 0))
);


ALTER TABLE public.listening OWNER TO postgres;

--
-- Name: listening_listening_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: lyric; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.lyric (
    lyric_id integer NOT NULL,
    track_id integer NOT NULL,
    text text NOT NULL
);


ALTER TABLE public.lyric OWNER TO postgres;

--
-- Name: lyric_lyric_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: moderation_decision; Type: TABLE; Schema: public; Owner: postgres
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


ALTER TABLE public.moderation_decision OWNER TO postgres;

--
-- Name: moderation_decision_decision_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: payment; Type: TABLE; Schema: public; Owner: postgres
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


ALTER TABLE public.payment OWNER TO postgres;

--
-- Name: payment_payment_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: person; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.person (
    person_id integer NOT NULL,
    name character varying(200) NOT NULL
);


ALTER TABLE public.person OWNER TO postgres;

--
-- Name: person_person_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: playlist; Type: TABLE; Schema: public; Owner: postgres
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


ALTER TABLE public.playlist OWNER TO postgres;

--
-- Name: playlist_playlist_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: playlist_track; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.playlist_track (
    playlist_id integer NOT NULL,
    track_id integer NOT NULL,
    "position" smallint NOT NULL,
    added_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT playlist_track_position_check CHECK (("position" > 0))
);


ALTER TABLE public.playlist_track OWNER TO postgres;

--
-- Name: refund; Type: TABLE; Schema: public; Owner: postgres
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


ALTER TABLE public.refund OWNER TO postgres;

--
-- Name: refund_refund_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: role; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.role (
    role_id integer NOT NULL,
    name character varying(50) NOT NULL
);


ALTER TABLE public.role OWNER TO postgres;

--
-- Name: role_role_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: subscription; Type: TABLE; Schema: public; Owner: postgres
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


ALTER TABLE public.subscription OWNER TO postgres;

--
-- Name: subscription_plan; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.subscription_plan (
    plan_id integer NOT NULL,
    name character varying(100) NOT NULL,
    price numeric(10,2) NOT NULL,
    period_days smallint NOT NULL,
    CONSTRAINT subscription_plan_period_days_check CHECK ((period_days > 0)),
    CONSTRAINT subscription_plan_price_check CHECK ((price >= (0)::numeric))
);


ALTER TABLE public.subscription_plan OWNER TO postgres;

--
-- Name: subscription_plan_plan_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: subscription_subscription_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: track; Type: TABLE; Schema: public; Owner: postgres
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


ALTER TABLE public.track OWNER TO postgres;

--
-- Name: track_featured_artist; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.track_featured_artist (
    track_id integer NOT NULL,
    artist_id integer NOT NULL,
    "position" smallint NOT NULL,
    CONSTRAINT track_featured_artist_position_check CHECK (("position" > 0))
);


ALTER TABLE public.track_featured_artist OWNER TO postgres;

--
-- Name: track_person; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.track_person (
    track_id integer NOT NULL,
    person_id integer NOT NULL,
    role public.person_role NOT NULL
);


ALTER TABLE public.track_person OWNER TO postgres;

--
-- Name: track_track_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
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
-- Name: user_role; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.user_role (
    user_id integer NOT NULL,
    role_id integer NOT NULL
);


ALTER TABLE public.user_role OWNER TO postgres;

--
-- Data for Name: action_log; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.action_log (log_id, user_id, action, object_type, object_id, created_at) FROM stdin;
1	3	Одобрение трека	track	1	2026-12-03 01:24:25.005225
2	4	Создание альбома	playlist	2	2026-12-03 01:24:25.005225
3	3	Одобрение трека	track	6	2026-12-16 15:57:30.134963
4	4	Оформление возврата	refund	3	2026-12-16 16:00:39.534447
5	3	изменение	track	8	2026-12-16 16:16:00.533057
6	3	изменение	track	8	2026-12-16 16:16:08.315792
7	4	изменение	track	8	2026-12-16 16:16:50.950705
8	4	создание	image	3	2026-12-16 16:21:31.499431
9	4	изменение	image	3	2026-12-16 16:21:42.972206
10	4	изменение	artist	2	2026-12-16 16:22:04.598861
11	4	изменение	artist	2	2026-12-16 16:22:19.356822
12	4	изменение	image	3	2026-12-16 16:23:14.595371
13	4	создание	image	4	2026-12-16 16:24:05.76882
14	4	изменение	artist	5	2026-12-16 16:24:25.927145
15	4	изменение	app_user	1	2026-12-16 16:26:36.578337
16	4	создание	artist	7	2026-12-16 16:43:05.109398
17	3	создание	moderation_decision	6	2026-12-17 17:17:02.643219
18	3	решение модерации: Одобрен	track	2	2026-12-17 17:17:02.643219
19	4	создание	artist	8	2026-12-17 18:12:53.735623
20	4	создание	artist	9	2026-12-17 18:13:57.926562
21	3	создание	moderation_decision	7	2026-12-17 18:28:43.239617
22	3	решение модерации: Отклонён	track	10	2026-12-17 18:28:43.239617
23	4	назначение представителя	artist	8	2026-12-17 18:30:43.740284
24	4	назначение представителя	artist	9	2026-12-17 18:34:41.10946
25	3	создание	moderation_decision	8	2026-12-17 18:41:03.216665
26	3	решение модерации: Одобрен	track	11	2026-12-17 18:41:03.216665
27	4	создание	subscription	4	2026-12-17 18:49:47.34681
28	3	создание	moderation_decision	9	2026-12-17 19:26:49.309686
29	3	решение модерации: Одобрен	track	12	2026-12-17 19:26:49.309686
30	4	удаление	genre	11	2026-12-17 21:22:56.006356
31	4	изменение	playlist	2	2026-12-17 22:37:18.59906
32	4	изменение	playlist	2	2026-12-17 22:37:25.645392
33	4	создание	playlist	10	2026-12-17 22:44:43.788966
34	4	деактивация	app_user	1	2026-12-17 22:52:40.022373
35	4	восстановление	app_user	1	2026-12-17 22:52:44.805324
36	4	деактивация	app_user	1	2026-12-17 23:05:06.446971
37	4	восстановление	app_user	1	2026-12-17 23:05:11.888886
\.


--
-- Data for Name: age_rating; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.age_rating (age_rating_id, code, min_age) FROM stdin;
1	0+	0
2	6+	6
3	12+	12
4	16+	16
5	18+	18
\.


--
-- Data for Name: app_user; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.app_user (user_id, phone, email, password, nickname, birth_date, marketing_consent, is_active, created_at, pd_consent_at) FROM stdin;
2	+79992223344	mia@jackrabbit.ru	pbkdf2:sha256:1000000$6MhCegSkCiCp2cVH$e20547fbbd45a3b1a920dcc3b28e2497d3e6a985159ebd4370ce7987f1f5f2e5	mia_wallace	1995-07-19	f	t	2026-12-03 00:37:35.328071	2026-01-11 11:30:00
3	\N	kd6_37@lapd.ru	pbkdf2:sha256:1000000$oZju43m3RjqeCSKz$6dc675a175f7bf9bace08cc62d928e4771623281364d4fbed7749bfc5610945c	officer_k	1991-02-25	f	t	2026-12-03 00:37:35.328071	2026-01-05 09:00:00
4	+79994445566	bateman@pierce.ru	pbkdf2:sha256:1000000$RJYgLxJvEPsffzwH$1e696f793922c3595897af15c4b01329dd0902929dc9833c4505e9777c1bcc4b	patrick_bateman	1994-11-08	t	t	2026-12-03 00:37:35.328071	2026-01-06 14:15:00
1	+79991112233	soap@paperstreet.ru	pbkdf2:sha256:1000000$VvaEeCRxMRJdv6Kh$6f1f9e0b6600dc5df007bfba0c8d2531112c01082ad710ac507d9d5e07835fba	tylerderden	1999-01-12	t	t	2026-12-03 00:37:35.328071	2026-01-10 10:00:00
7	\N	benan@gmail.com	pbkdf2:sha256:1000000$zedNTHxnZh2Eap0h$07da48651e9f687903d018b88b28e985ac9ada8afe6c63df733fe21b3191e849	benan	2007-07-09	t	t	2026-12-17 18:47:05.998112	2026-12-17 18:47:05.998112
6	\N	jonny_silverhand@gmail.com	pbkdf2:sha256:1000000$OimFQ9qtzjjDz5eZ$0cb3a7fe96b3b63263a1d299069e251a01f45f42556dd5e4efa1c1085c992719	JonnySilverhand	2001-01-01	f	t	2026-12-16 16:07:54.20054	2026-12-16 16:07:54.20054
\.


--
-- Data for Name: artist; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.artist (artist_id, name, short_description, image_id) FROM stdin;
1	Crystal Castles	Канадская электронная группа из Торонто	1
3	BONES	Американский андеграунд-рэпер, основатель TeamSESH	\N
4	Black Sabbath	Британская рок-группа, основатели хэви-метала	\N
6	Слава КПСС	Российский хип-хоп исполнитель и баттл-рэпер	\N
2	Radiohead	Британская рок-группа из Оксфордшира	3
5	David Bowie	Британский рок-музыкант и автор песен	4
7	Yung Lean	Шведский рэп-исполнитель. Стал популярным благодаря YouTube.	\N
8	Molchat Doma	Белорусская постпанк-группа из Минска, сочетающая в своём творчестве синти-поп и нью-вейв.	6
9	Ploho	Новосибирская постпанк-группа, основанная в 2013 году. Считается представителем «новой русской волны» 2010-х. С 2016 года у группы появился сайд-проект Bitcevsky Park, играющий «холодный» и более мрачный пост-панк.	7
\.


--
-- Data for Name: artist_representative; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.artist_representative (user_id, artist_id) FROM stdin;
2	1
2	2
2	3
2	4
2	5
2	6
4	1
4	3
4	4
4	6
4	2
4	5
4	7
2	9
\.


--
-- Data for Name: artist_user_count; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.artist_user_count (artist_user_count_id, artist_id, period_month, users_count, created_at) FROM stdin;
2	2	2026-01-01	720	2026-12-03 01:22:45.258692
1	1	2026-01-01	900	2026-12-03 01:22:45.258692
\.


--
-- Data for Name: chart_entry; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.chart_entry (period_month, track_id, "position", plays_count) FROM stdin;
2026-01-01	1	1	1600
2026-01-01	2	2	1250
\.


--
-- Data for Name: favorite_playlist; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.favorite_playlist (user_id, playlist_id, added_at) FROM stdin;
1	2	2026-12-03 01:21:06.0429
1	1	2026-12-17 15:02:13.587401
7	1	2026-12-17 18:50:16.560989
\.


--
-- Data for Name: favorite_track; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.favorite_track (user_id, track_id, added_at) FROM stdin;
1	2	2026-12-03 01:20:40.767912
1	7	2026-12-16 15:55:33.81299
1	4	2026-12-17 15:44:48.637793
1	11	2026-12-17 18:41:59.340178
7	9	2026-12-17 18:50:49.713467
\.


--
-- Data for Name: genre; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.genre (genre_id, name) FROM stdin;
1	Синти-поп
2	Клауд-рэп
3	Альтернативный рок
4	Техно
5	Дип-соул
6	Блюз-рок
7	Гранж
8	Поп-рок
9	Латиноамериканский фолк
10	Панк-рок
12	Синти-рок
13	Хип-хоп
14	Шугейз
15	Постпанк
\.


--
-- Data for Name: image; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.image (image_id, url, uploaded_by, created_at) FROM stdin;
1	https://placehold.co	2	2026-12-03 00:55:53.138918
2	https://placehold.co/300x300	1	2026-12-16 15:56:05.326426
3	https://thumb.wikimedia.org/wikipedia/ru/thumb/6/6c/Radiohead.bends.jpg/330px-Radiohead.bends.jpg?utm_source=ru.wikipedia.org&utm_campaign=parser&utm_content=thumbnail	4	2026-12-16 16:21:31.499431
4	https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcRgkawC39-R7aoNUya3kBCxZZ3KEFPB8Jwqac3pdiZIVg&s=10	4	2026-12-16 16:24:05.76882
5	https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcRkmXp1DUkNKXzwkjsmlGip38dVxZevW-4hd0t7mbRCGItvWWI3qHfNbvY&s=10	1	2026-12-17 01:57:51.160233
6	https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcT19qKmy4Wy1m6ZMMPpGkxlUrg7Hx0mA0QWPRVH4NOPRnQvBA46vnTDxPVV&s=10	4	2026-12-17 18:12:53.735623
7	https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcQSk-E2yubLdzlJnkRb97hktSa1Nc3TuhstLhgEQXp_oCPXaIHvmVPJHus&s=10	4	2026-12-17 18:13:57.926562
8	https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcRl7t2YpHBHAso00uFvkzDqJ--I4rUTdPu13OfoBQQRx2F9WtuALGmTeA&s=10	2	2026-12-17 18:40:13.073313
9	https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcQSD7hFeQat6GuPzz1hv4z6lMG32lhmW9VOjm4gWyg7Kf1lQtU0wc-A05o&s=10	2	2026-12-17 19:18:26.349533
10	https://iamlp.ru/upload/iblock/ab4/g48qjfg10k9a1eqossb76qbe2dwygq9q/radiohead_in_rainbows_vinyl_iamlp_1.webp	2	2026-12-17 19:22:59.283309
\.


--
-- Data for Name: label; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.label (label_id, name) FROM stdin;
1	Polydor / Fiction
2	G59 Records
3	Parlophone / EMI
4	Junior Boy's Own
5	Music City
6	TeamSESH
7	East West
8	A&M
9	RCA
10	Gaumont Television US / Lakeshore
11	Ренессанс / Антихайп
12	Downtown / Warner
13	Chrysalis
14	The Fence
15	Creation Records
16	ГрОб Records / Выргород
17	Свет и Тени
\.


--
-- Data for Name: listening; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.listening (listening_id, user_id, track_id, started_at, seconds_played) FROM stdin;
1	1	1	2026-01-20 18:00:00	228
2	1	2	2026-01-20 18:05:00	238
3	2	3	2026-01-21 09:15:00	139
4	1	1	2026-01-20 18:00:00	228
5	1	2	2026-01-20 18:05:00	238
6	2	3	2026-01-21 09:15:00	139
7	1	5	2026-12-16 02:01:01.423484	0
9	1	1	2026-12-16 02:01:25.463266	0
8	1	5	2026-12-16 02:01:07.627495	0
10	1	1	2026-12-16 14:54:25.973949	180
11	2	7	2026-12-16 13:57:12.259686	200
12	6	2	2026-12-16 16:08:06.593478	0
13	2	1	2026-12-16 16:31:18.709349	0
14	2	2	2026-12-16 16:32:05.258215	0
15	2	1	2026-12-16 16:32:06.39548	0
16	2	3	2026-12-16 16:32:07.347224	0
17	2	4	2026-12-16 16:32:08.118545	0
18	2	5	2026-12-16 16:32:09.071094	0
19	2	6	2026-12-16 16:32:09.999662	0
20	2	7	2026-12-16 16:32:13.515165	0
21	1	9	2026-12-17 01:37:13.791041	0
22	1	9	2026-12-17 15:01:44.701524	0
23	1	1	2026-12-17 16:22:49.802922	0
24	1	1	2026-12-17 16:23:34.315939	0
25	1	2	2026-12-17 16:23:36.913617	0
26	2	9	2026-12-17 16:27:18.626957	0
27	2	3	2026-12-17 16:27:33.656057	0
28	1	11	2026-12-17 18:41:34.216208	0
29	1	12	2026-12-17 20:58:09.741793	0
\.


--
-- Data for Name: lyric; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.lyric (lyric_id, track_id, text) FROM stdin;
6	4	We sail through endless skies, stars shine like eyes...
4	1	It's hard to say, it's hard to say...
5	2	When you were here before, couldn't look you in the eye....
10	11	Прохладная осень, лёгкий шелест дубин\r\nСтучат молоточки по клавишам спин\r\nЭта песня простая, её ноты просты...
\.


--
-- Data for Name: moderation_decision; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.moderation_decision (decision_id, track_id, moderator_id, decision, reason, decided_at) FROM stdin;
1	1	3	Одобрен	\N	2026-12-03 01:23:26.597583
2	2	3	Одобрен	\N	2026-12-03 01:23:26.597583
3	1	3	Одобрен	\N	2026-12-03 01:23:30.343212
4	2	3	Одобрен	\N	2026-12-03 01:23:30.343212
5	6	3	Одобрен	\N	2026-12-16 15:56:43.612138
6	2	3	Одобрен	\N	2026-12-17 17:17:02.643219
7	10	3	Отклонён	Не может быть такого трека	2026-12-17 18:28:43.239617
8	11	3	Одобрен	\N	2026-12-17 18:41:03.216665
9	12	3	Одобрен	\N	2026-12-17 19:26:49.309686
10	3	3	Одобрен	\N	2026-12-03 01:23:26.597583
11	4	3	Одобрен	\N	2026-12-03 01:23:26.597583
12	5	3	Одобрен	\N	2026-12-03 01:23:26.597583
13	7	3	Одобрен	\N	2026-12-16 15:53:08.363205
14	9	3	Одобрен	\N	2026-12-17 01:20:02.734403
\.


--
-- Data for Name: payment; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.payment (payment_id, user_id, subscription_id, amount, paid_at, external_id) FROM stdin;
1	1	1	299.00	2026-01-10 10:04:55	pay_001
2	2	2	199.00	2026-01-12 11:59:50	pay_002
\.


--
-- Data for Name: person; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.person (person_id, name) FROM stdin;
1	Ethan Kath
2	Alice Glass
3	Scott Arceneaux Jr.
4	Aristos Petrou
5	Thom Yorke
6	Jonny Greenwood
7	Colin Greenwood
8	Ed O'Brien
9	Philip Selway
10	Albert Hammond
11	Mike Hazlewood
12	Rick Smith
13	Karl Hyde
14	Darren Emerson
15	William Pulliam
16	Al Tanner
17	Eric Dingus
18	Elmo Kennedy O'Connor
19	Tony Iommi
20	Geezer Butler
21	Bill Ward
22	Ozzy Osbourne
23	Chris Cornell
24	David Bowie
25	Rodrigo Amarante
26	Вячеслав Карелин
27	Brian Burton
28	Gian Franco Reverberi
29	Gian Piero Reverberi
30	Thomas Callaway
31	Billy Idol
32	Steve Stevens
33	RXLLIN
34	Neil Halstead
35	Роман Неумоев
36	Андрей Дегтярёв
37	Ethan Kath
38	Alice Glass
39	Scott Arceneaux Jr.
40	Aristos Petrou
41	Thom Yorke
42	Jonny Greenwood
43	Colin Greenwood
44	Ed O'Brien
45	Philip Selway
46	Albert Hammond
47	Mike Hazlewood
48	Rick Smith
49	Karl Hyde
50	Darren Emerson
51	William Pulliam
52	Al Tanner
53	Eric Dingus
54	Elmo Kennedy O'Connor
55	Tony Iommi
56	Geezer Butler
57	Bill Ward
58	Ozzy Osbourne
59	Chris Cornell
60	David Bowie
61	Rodrigo Amarante
62	Вячеслав Карелин
63	Brian Burton
64	Gian Franco Reverberi
65	Gian Piero Reverberi
66	Thomas Callaway
67	Billy Idol
68	Steve Stevens
69	RXLLIN
70	Neil Halstead
71	Роман Неумоев
72	Андрей Дегтярёв
\.


--
-- Data for Name: playlist; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.playlist (playlist_id, title, image_id, description, kind, created_by, is_blocked, is_private, album, compilation, main_artist_id, release_date, created_at, updated_at) FROM stdin;
3	for making soap	\N	\N	Пользовательский	1	t	f	f	f	\N	\N	2026-12-16 16:10:42.342639	2026-12-17 01:50:14.33112
1	Для мыловарения	5	Пока топится жир	Пользовательский	1	f	f	f	f	\N	\N	2026-12-03 01:19:43.631166	2026-12-17 02:00:20.397011
4	а	\N	\N	Пользовательский	1	t	f	f	f	\N	\N	2026-12-17 15:59:36.805389	2026-12-17 15:59:36.805389
2	Pablo Honey	\N	Студийный альбом Radiohead	Редакционный	4	f	f	t	f	2	1993-02-22	2026-12-03 01:19:43.631166	2026-12-17 22:37:25.645392
10	проверка	\N	\N	Редакционный	4	f	f	f	t	\N	2026-12-17	2026-12-17 22:44:43.788966	2026-12-17 22:44:43.788966
\.


--
-- Data for Name: playlist_track; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.playlist_track (playlist_id, track_id, "position", added_at) FROM stdin;
1	1	1	2026-12-03 01:20:03.353957
1	3	2	2026-12-03 01:20:03.353957
2	2	1	2026-12-03 01:20:03.353957
1	7	3	2026-12-16 15:55:19.85293
10	3	1	2026-12-17 22:48:21.15022
\.


--
-- Data for Name: refund; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.refund (refund_id, payment_id, amount, reason, refunded_at, external_id) FROM stdin;
1	2	50.00	Частичный возврат при отмене	2026-01-20 15:05:00	ref_001
3	2	149.00	Полный возврат по обращению слушателя	2026-12-16 16:00:09.881219	ref_full_002
\.


--
-- Data for Name: role; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.role (role_id, name) FROM stdin;
1	Слушатель
2	Представитель исполнителя
3	Модератор
4	Редактор
5	Администратор
\.


--
-- Data for Name: subscription; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.subscription (subscription_id, user_id, plan_id, started_at, expires_at, cancelled_at) FROM stdin;
1	1	2	2026-12-15 15:51:32.790748	2027-01-15 15:51:32.790748	\N
2	2	1	2026-12-14 15:58:33.551415	2027-01-13 15:58:33.551415	2026-12-16 16:00:23.567158
4	7	2	2026-12-17 18:49:13	2027-12-17 18:49:18	\N
\.


--
-- Data for Name: subscription_plan; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.subscription_plan (plan_id, name, price, period_days) FROM stdin;
1	Базовый	199.00	30
2	Премиум	299.00	30
3	Годовой максимум	2490.00	365
\.


--
-- Data for Name: track; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.track (track_id, title, main_artist_id, audio_url, duration_sec, image_id, age_rating_id, genre_id, label_id, phonogram_source, status, proposed_by, created_at, published_at) FROM stdin;
3	HDMI	3	https://examplee.com	139	\N	5	2	6	TeamSESH	Опубликован	2	2026-12-03 01:17:27.706122	2026-01-18
4	Planet Caravan (Remastered 2009)	4	https://exampleee.com	168	\N	3	6	3	Vertigo	Опубликован	2	2026-12-03 01:17:27.706122	2026-01-19
5	Heroes	5	https://example.com	371	\N	2	8	9	RCA Records	Опубликован	2	2026-12-03 01:17:27.706122	2026-01-20
7	Not In Love	1	https://example.com/not_in_love.mp3	200	\N	4	1	1	Polydor Records	Опубликован	2	2026-12-16 15:53:08.363205	2026-12-16
6	Духовная нищанка	6	https://exampleeee.com	210	\N	5	13	11	Антихайп	Опубликован	2	2026-12-03 01:17:27.706122	2026-12-16
8	Новый сингл (на модерации)	1	https://example.com/new_single.mp3	195	\N	4	1	1	Polydor Records	Снят	2	2026-12-16 16:13:11.82446	2026-12-16
1	Celestica	1	https://example.com	186	1	4	1	1	Polydor Records	Опубликован	2	2026-12-03 01:17:27.706122	2026-01-15
2	Creep	2	https://example.com	238	\N	4	3	3	Parlophone	Опубликован	2	2026-12-03 01:17:27.706122	2026-01-16
10	ploho	2	http://127.0.0.1:5000/static/audio/файл.mp3	1	\N	1	13	3	\N	Отклонён	2	2026-12-17 18:15:46.334175	\N
11	По краю острова	9	http://127.0.0.1:5000/static/audio/файл.mp3	221	8	1	15	8	\N	Опубликован	2	2026-12-17 18:40:13.073313	2026-12-17
13	All I Need	2	http://127.0.0.1:5000/static/audio/файл.mp3	289	10	3	3	3	LLLP, XL	На модерации	2	2026-12-17 19:22:59.283309	\N
14	Street Spirit	2	http://127.0.0.1:5000/static/audio/файл.mp3	323	\N	1	3	\N	\N	На модерации	2	2026-12-17 19:24:01.428757	\N
9	Sunrise (0+)	1	https://example.com/sunrise.mp3	180	\N	1	1	1	Polydor Records	Опубликован	2	2026-12-17 01:20:02.734403	2026-12-17
12	Город устал	9	http://127.0.0.1:5000/static/audio/файл.mp3	267	9	4	15	17	SPRL	Опубликован	2	2026-12-17 19:18:26.349533	2026-12-17
\.


--
-- Data for Name: track_featured_artist; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.track_featured_artist (track_id, artist_id, "position") FROM stdin;
10	8	1
11	8	1
\.


--
-- Data for Name: track_person; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.track_person (track_id, person_id, role) FROM stdin;
12	35	Автор музыки
12	26	Автор текста
12	36	Автор музыки
13	5	Автор музыки
13	6	Автор музыки
13	41	Автор текста
13	27	Автор текста
13	40	Автор музыки
\.


--
-- Data for Name: user_role; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.user_role (user_id, role_id) FROM stdin;
1	1
2	1
2	2
3	3
4	4
4	5
6	1
7	1
4	3
7	4
\.


--
-- Name: action_log_log_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.action_log_log_id_seq', 37, true);


--
-- Name: age_rating_age_rating_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.age_rating_age_rating_id_seq', 7, true);


--
-- Name: app_user_user_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.app_user_user_id_seq', 7, true);


--
-- Name: artist_artist_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.artist_artist_id_seq', 9, true);


--
-- Name: artist_user_count_artist_user_count_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.artist_user_count_artist_user_count_id_seq', 4, true);


--
-- Name: genre_genre_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.genre_genre_id_seq', 16, true);


--
-- Name: image_image_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.image_image_id_seq', 10, true);


--
-- Name: label_label_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.label_label_id_seq', 19, true);


--
-- Name: listening_listening_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.listening_listening_id_seq', 29, true);


--
-- Name: lyric_lyric_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.lyric_lyric_id_seq', 10, true);


--
-- Name: moderation_decision_decision_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.moderation_decision_decision_id_seq', 14, true);


--
-- Name: payment_payment_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.payment_payment_id_seq', 3, true);


--
-- Name: person_person_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.person_person_id_seq', 72, true);


--
-- Name: playlist_playlist_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.playlist_playlist_id_seq', 10, true);


--
-- Name: refund_refund_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.refund_refund_id_seq', 3, true);


--
-- Name: role_role_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.role_role_id_seq', 10, true);


--
-- Name: subscription_plan_plan_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.subscription_plan_plan_id_seq', 5, true);


--
-- Name: subscription_subscription_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.subscription_subscription_id_seq', 4, true);


--
-- Name: track_track_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.track_track_id_seq', 14, true);


--
-- Name: action_log action_log_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.action_log
    ADD CONSTRAINT action_log_pkey PRIMARY KEY (log_id);


--
-- Name: age_rating age_rating_code_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.age_rating
    ADD CONSTRAINT age_rating_code_key UNIQUE (code);


--
-- Name: age_rating age_rating_min_age_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.age_rating
    ADD CONSTRAINT age_rating_min_age_key UNIQUE (min_age);


--
-- Name: age_rating age_rating_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.age_rating
    ADD CONSTRAINT age_rating_pkey PRIMARY KEY (age_rating_id);


--
-- Name: app_user app_user_email_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.app_user
    ADD CONSTRAINT app_user_email_key UNIQUE (email);


--
-- Name: app_user app_user_nickname_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.app_user
    ADD CONSTRAINT app_user_nickname_key UNIQUE (nickname);


--
-- Name: app_user app_user_phone_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.app_user
    ADD CONSTRAINT app_user_phone_key UNIQUE (phone);


--
-- Name: app_user app_user_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.app_user
    ADD CONSTRAINT app_user_pkey PRIMARY KEY (user_id);


--
-- Name: artist artist_image_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.artist
    ADD CONSTRAINT artist_image_id_key UNIQUE (image_id);


--
-- Name: artist artist_name_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.artist
    ADD CONSTRAINT artist_name_key UNIQUE (name);


--
-- Name: artist artist_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.artist
    ADD CONSTRAINT artist_pkey PRIMARY KEY (artist_id);


--
-- Name: artist_representative artist_representative_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.artist_representative
    ADD CONSTRAINT artist_representative_pkey PRIMARY KEY (user_id, artist_id);


--
-- Name: artist_user_count artist_user_count_artist_id_period_month_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.artist_user_count
    ADD CONSTRAINT artist_user_count_artist_id_period_month_key UNIQUE (artist_id, period_month);


--
-- Name: artist_user_count artist_user_count_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.artist_user_count
    ADD CONSTRAINT artist_user_count_pkey PRIMARY KEY (artist_user_count_id);


--
-- Name: chart_entry chart_entry_period_month_position_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.chart_entry
    ADD CONSTRAINT chart_entry_period_month_position_key UNIQUE (period_month, "position");


--
-- Name: chart_entry chart_entry_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.chart_entry
    ADD CONSTRAINT chart_entry_pkey PRIMARY KEY (period_month, track_id);


--
-- Name: favorite_playlist favorite_playlist_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.favorite_playlist
    ADD CONSTRAINT favorite_playlist_pkey PRIMARY KEY (user_id, playlist_id);


--
-- Name: favorite_track favorite_track_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.favorite_track
    ADD CONSTRAINT favorite_track_pkey PRIMARY KEY (user_id, track_id);


--
-- Name: genre genre_name_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.genre
    ADD CONSTRAINT genre_name_key UNIQUE (name);


--
-- Name: genre genre_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.genre
    ADD CONSTRAINT genre_pkey PRIMARY KEY (genre_id);


--
-- Name: image image_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.image
    ADD CONSTRAINT image_pkey PRIMARY KEY (image_id);


--
-- Name: image image_url_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.image
    ADD CONSTRAINT image_url_key UNIQUE (url);


--
-- Name: label label_name_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.label
    ADD CONSTRAINT label_name_key UNIQUE (name);


--
-- Name: label label_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.label
    ADD CONSTRAINT label_pkey PRIMARY KEY (label_id);


--
-- Name: listening listening_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.listening
    ADD CONSTRAINT listening_pkey PRIMARY KEY (listening_id);


--
-- Name: lyric lyric_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.lyric
    ADD CONSTRAINT lyric_pkey PRIMARY KEY (lyric_id);


--
-- Name: lyric lyric_track_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.lyric
    ADD CONSTRAINT lyric_track_id_key UNIQUE (track_id);


--
-- Name: moderation_decision moderation_decision_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.moderation_decision
    ADD CONSTRAINT moderation_decision_pkey PRIMARY KEY (decision_id);


--
-- Name: payment payment_external_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payment
    ADD CONSTRAINT payment_external_id_key UNIQUE (external_id);


--
-- Name: payment payment_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payment
    ADD CONSTRAINT payment_pkey PRIMARY KEY (payment_id);


--
-- Name: payment payment_subscription_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payment
    ADD CONSTRAINT payment_subscription_id_key UNIQUE (subscription_id);


--
-- Name: person person_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.person
    ADD CONSTRAINT person_pkey PRIMARY KEY (person_id);


--
-- Name: playlist playlist_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.playlist
    ADD CONSTRAINT playlist_pkey PRIMARY KEY (playlist_id);


--
-- Name: playlist_track playlist_track_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.playlist_track
    ADD CONSTRAINT playlist_track_pkey PRIMARY KEY (playlist_id, track_id);


--
-- Name: playlist_track playlist_track_playlist_id_position_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.playlist_track
    ADD CONSTRAINT playlist_track_playlist_id_position_key UNIQUE (playlist_id, "position");


--
-- Name: refund refund_external_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.refund
    ADD CONSTRAINT refund_external_id_key UNIQUE (external_id);


--
-- Name: refund refund_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.refund
    ADD CONSTRAINT refund_pkey PRIMARY KEY (refund_id);


--
-- Name: role role_name_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.role
    ADD CONSTRAINT role_name_key UNIQUE (name);


--
-- Name: role role_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.role
    ADD CONSTRAINT role_pkey PRIMARY KEY (role_id);


--
-- Name: subscription subscription_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.subscription
    ADD CONSTRAINT subscription_pkey PRIMARY KEY (subscription_id);


--
-- Name: subscription_plan subscription_plan_name_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.subscription_plan
    ADD CONSTRAINT subscription_plan_name_key UNIQUE (name);


--
-- Name: subscription_plan subscription_plan_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.subscription_plan
    ADD CONSTRAINT subscription_plan_pkey PRIMARY KEY (plan_id);


--
-- Name: track_featured_artist track_featured_artist_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.track_featured_artist
    ADD CONSTRAINT track_featured_artist_pkey PRIMARY KEY (track_id, artist_id);


--
-- Name: track_person track_person_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.track_person
    ADD CONSTRAINT track_person_pkey PRIMARY KEY (track_id, person_id, role);


--
-- Name: track track_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.track
    ADD CONSTRAINT track_pkey PRIMARY KEY (track_id);


--
-- Name: user_role user_role_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.user_role
    ADD CONSTRAINT user_role_pkey PRIMARY KEY (user_id, role_id);


--
-- Name: playlist_track trg_check_album_immutable; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_check_album_immutable BEFORE DELETE OR UPDATE ON public.playlist_track FOR EACH ROW EXECUTE FUNCTION public.check_album_immutable();


--
-- Name: favorite_playlist trg_check_private_or_blocked; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_check_private_or_blocked BEFORE INSERT ON public.favorite_playlist FOR EACH ROW EXECUTE FUNCTION public.check_private_or_blocked();


--
-- Name: refund trg_check_refund_amount; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_check_refund_amount BEFORE INSERT OR UPDATE OF payment_id, amount ON public.refund FOR EACH ROW EXECUTE FUNCTION public.check_refund_amount();


--
-- Name: subscription trg_check_subscription_overlap; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_check_subscription_overlap BEFORE INSERT OR UPDATE OF user_id, started_at, expires_at, cancelled_at ON public.subscription FOR EACH ROW EXECUTE FUNCTION public.check_subscription_overlap();


--
-- Name: track trg_check_track_representative; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_check_track_representative BEFORE INSERT OR UPDATE OF proposed_by, main_artist_id ON public.track FOR EACH ROW EXECUTE FUNCTION public.check_track_representative();


--
-- Name: action_log action_log_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.action_log
    ADD CONSTRAINT action_log_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.app_user(user_id);


--
-- Name: artist artist_image_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.artist
    ADD CONSTRAINT artist_image_id_fkey FOREIGN KEY (image_id) REFERENCES public.image(image_id) ON DELETE SET NULL;


--
-- Name: artist_representative artist_representative_artist_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.artist_representative
    ADD CONSTRAINT artist_representative_artist_id_fkey FOREIGN KEY (artist_id) REFERENCES public.artist(artist_id);


--
-- Name: artist_representative artist_representative_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.artist_representative
    ADD CONSTRAINT artist_representative_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.app_user(user_id);


--
-- Name: artist_user_count artist_user_count_artist_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.artist_user_count
    ADD CONSTRAINT artist_user_count_artist_id_fkey FOREIGN KEY (artist_id) REFERENCES public.artist(artist_id) ON DELETE CASCADE;


--
-- Name: chart_entry chart_entry_track_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.chart_entry
    ADD CONSTRAINT chart_entry_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track(track_id) ON DELETE CASCADE;


--
-- Name: favorite_playlist favorite_playlist_playlist_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.favorite_playlist
    ADD CONSTRAINT favorite_playlist_playlist_id_fkey FOREIGN KEY (playlist_id) REFERENCES public.playlist(playlist_id) ON DELETE CASCADE;


--
-- Name: favorite_playlist favorite_playlist_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.favorite_playlist
    ADD CONSTRAINT favorite_playlist_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.app_user(user_id) ON DELETE CASCADE;


--
-- Name: favorite_track favorite_track_track_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.favorite_track
    ADD CONSTRAINT favorite_track_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track(track_id) ON DELETE CASCADE;


--
-- Name: favorite_track favorite_track_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.favorite_track
    ADD CONSTRAINT favorite_track_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.app_user(user_id) ON DELETE CASCADE;


--
-- Name: image image_uploaded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.image
    ADD CONSTRAINT image_uploaded_by_fkey FOREIGN KEY (uploaded_by) REFERENCES public.app_user(user_id) ON DELETE SET NULL;


--
-- Name: listening listening_track_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.listening
    ADD CONSTRAINT listening_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track(track_id) ON DELETE RESTRICT;


--
-- Name: listening listening_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.listening
    ADD CONSTRAINT listening_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.app_user(user_id) ON DELETE RESTRICT;


--
-- Name: lyric lyric_track_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.lyric
    ADD CONSTRAINT lyric_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track(track_id) ON DELETE CASCADE;


--
-- Name: moderation_decision moderation_decision_moderator_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.moderation_decision
    ADD CONSTRAINT moderation_decision_moderator_id_fkey FOREIGN KEY (moderator_id) REFERENCES public.app_user(user_id);


--
-- Name: moderation_decision moderation_decision_track_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.moderation_decision
    ADD CONSTRAINT moderation_decision_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track(track_id);


--
-- Name: payment payment_subscription_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payment
    ADD CONSTRAINT payment_subscription_id_fkey FOREIGN KEY (subscription_id) REFERENCES public.subscription(subscription_id);


--
-- Name: payment payment_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payment
    ADD CONSTRAINT payment_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.app_user(user_id);


--
-- Name: playlist playlist_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.playlist
    ADD CONSTRAINT playlist_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.app_user(user_id);


--
-- Name: playlist playlist_image_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.playlist
    ADD CONSTRAINT playlist_image_id_fkey FOREIGN KEY (image_id) REFERENCES public.image(image_id) ON DELETE SET NULL;


--
-- Name: playlist playlist_main_artist_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.playlist
    ADD CONSTRAINT playlist_main_artist_id_fkey FOREIGN KEY (main_artist_id) REFERENCES public.artist(artist_id);


--
-- Name: playlist_track playlist_track_playlist_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.playlist_track
    ADD CONSTRAINT playlist_track_playlist_id_fkey FOREIGN KEY (playlist_id) REFERENCES public.playlist(playlist_id) ON DELETE CASCADE;


--
-- Name: playlist_track playlist_track_track_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.playlist_track
    ADD CONSTRAINT playlist_track_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track(track_id) ON DELETE CASCADE;


--
-- Name: refund refund_payment_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.refund
    ADD CONSTRAINT refund_payment_id_fkey FOREIGN KEY (payment_id) REFERENCES public.payment(payment_id);


--
-- Name: subscription subscription_plan_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.subscription
    ADD CONSTRAINT subscription_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.subscription_plan(plan_id);


--
-- Name: subscription subscription_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.subscription
    ADD CONSTRAINT subscription_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.app_user(user_id);


--
-- Name: track track_age_rating_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.track
    ADD CONSTRAINT track_age_rating_id_fkey FOREIGN KEY (age_rating_id) REFERENCES public.age_rating(age_rating_id);


--
-- Name: track_featured_artist track_featured_artist_artist_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.track_featured_artist
    ADD CONSTRAINT track_featured_artist_artist_id_fkey FOREIGN KEY (artist_id) REFERENCES public.artist(artist_id);


--
-- Name: track_featured_artist track_featured_artist_track_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.track_featured_artist
    ADD CONSTRAINT track_featured_artist_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track(track_id) ON DELETE CASCADE;


--
-- Name: track track_genre_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.track
    ADD CONSTRAINT track_genre_id_fkey FOREIGN KEY (genre_id) REFERENCES public.genre(genre_id);


--
-- Name: track track_image_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.track
    ADD CONSTRAINT track_image_id_fkey FOREIGN KEY (image_id) REFERENCES public.image(image_id) ON DELETE SET NULL;


--
-- Name: track track_label_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.track
    ADD CONSTRAINT track_label_id_fkey FOREIGN KEY (label_id) REFERENCES public.label(label_id);


--
-- Name: track track_main_artist_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.track
    ADD CONSTRAINT track_main_artist_id_fkey FOREIGN KEY (main_artist_id) REFERENCES public.artist(artist_id);


--
-- Name: track_person track_person_person_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.track_person
    ADD CONSTRAINT track_person_person_id_fkey FOREIGN KEY (person_id) REFERENCES public.person(person_id);


--
-- Name: track_person track_person_track_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.track_person
    ADD CONSTRAINT track_person_track_id_fkey FOREIGN KEY (track_id) REFERENCES public.track(track_id) ON DELETE CASCADE;


--
-- Name: track track_proposed_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.track
    ADD CONSTRAINT track_proposed_by_fkey FOREIGN KEY (proposed_by) REFERENCES public.app_user(user_id);


--
-- Name: user_role user_role_role_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.user_role
    ADD CONSTRAINT user_role_role_id_fkey FOREIGN KEY (role_id) REFERENCES public.role(role_id);


--
-- Name: user_role user_role_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.user_role
    ADD CONSTRAINT user_role_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.app_user(user_id);


--
-- Name: SCHEMA public; Type: ACL; Schema: -; Owner: postgres
--

REVOKE USAGE ON SCHEMA public FROM PUBLIC;


--
-- PostgreSQL database dump complete
--

\unrestrict EMWQXCat6g6AdAL3HaekiLa2aMrTK8JeoMck8BfrAvRoWOtuBndfHHf7M2YAu2A

