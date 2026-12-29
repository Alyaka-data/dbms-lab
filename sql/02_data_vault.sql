-- В той же базе создаём хранилище. Поля loaded_at и src
-- указывают момент загрузки и таблицу источника.
BEGIN;
CREATE SCHEMA dv;

-- Хабы. Бизнес-ключ уникален, технический ключ выдаёт СУБД.
CREATE TABLE dv.hub_student (
    student_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    student_no text NOT NULL UNIQUE,
    loaded_at timestamptz NOT NULL,
    src text NOT NULL
);

CREATE TABLE dv.hub_teacher (
    teacher_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    staff_no text NOT NULL UNIQUE,
    loaded_at timestamptz NOT NULL,
    src text NOT NULL
);

CREATE TABLE dv.hub_practical (
    work_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    work_no integer NOT NULL UNIQUE,
    loaded_at timestamptz NOT NULL,
    src text NOT NULL
);

CREATE TABLE dv.hub_stage (
    stage_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    stage_code text NOT NULL UNIQUE,
    loaded_at timestamptz NOT NULL,
    src text NOT NULL
);

-- Связь между практической работой и её этапом.
CREATE TABLE dv.link_work_stage (
    work_id bigint REFERENCES dv.hub_practical,
    stage_id bigint REFERENCES dv.hub_stage,
    loaded_at timestamptz NOT NULL,
    src text NOT NULL,
    PRIMARY KEY (work_id, stage_id)
);

-- Связь участников с этапом. Номер различает повторные попытки
-- одного студента на одном этапе. Проверяющий назначен при старте.
CREATE TABLE dv.link_attempt (
    attempt_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    student_id bigint NOT NULL REFERENCES dv.hub_student,
    stage_id bigint NOT NULL REFERENCES dv.hub_stage,
    teacher_id bigint NOT NULL REFERENCES dv.hub_teacher,
    try_no integer NOT NULL,
    loaded_at timestamptz NOT NULL,
    src text NOT NULL,
    UNIQUE (student_id, stage_id, try_no)
);

-- Версию спутника определяет пара из ключа родителя
-- и времени загрузки. У каждого спутника один родитель.
CREATE TABLE dv.sat_student (
    student_id bigint REFERENCES dv.hub_student,
    loaded_at timestamptz,
    src text NOT NULL,
    full_name text NOT NULL,
    group_code text NOT NULL,
    PRIMARY KEY (student_id, loaded_at)
);

CREATE TABLE dv.sat_teacher (
    teacher_id bigint REFERENCES dv.hub_teacher,
    loaded_at timestamptz,
    src text NOT NULL,
    full_name text NOT NULL,
    PRIMARY KEY (teacher_id, loaded_at)
);

-- Название и цель работы могут меняться.
CREATE TABLE dv.sat_practical (
    work_id bigint REFERENCES dv.hub_practical,
    loaded_at timestamptz,
    src text NOT NULL,
    title text NOT NULL,
    goal text NOT NULL,
    PRIMARY KEY (work_id, loaded_at)
);

-- За каждым кодом этапа закреплена одна работа.
CREATE TABLE dv.sat_stage (
    stage_id bigint REFERENCES dv.hub_stage,
    loaded_at timestamptz,
    src text NOT NULL,
    step_no smallint NOT NULL,
    title text NOT NULL,
    task text NOT NULL,
    PRIMARY KEY (stage_id, loaded_at)
);

-- Спутник связи фиксирует состояние попытки при каждой перемене.
-- Прежняя версия сохраняется, даже когда результат уже проверен.
CREATE TABLE dv.sat_attempt (
    attempt_id bigint REFERENCES dv.link_attempt,
    loaded_at timestamptz,
    src text NOT NULL,
    started_at timestamptz NOT NULL,
    sent_at timestamptz,
    file_name text,
    checked_at timestamptz,
    verdict text,
    feedback text,
    PRIMARY KEY (attempt_id, loaded_at)
);

-- Индексы по внешним ключам, не стоящим в начале ключа таблицы.
CREATE INDEX ON dv.link_work_stage (stage_id);
CREATE INDEX ON dv.link_attempt (stage_id);
CREATE INDEX ON dv.link_attempt (teacher_id);
COMMIT;

SHOW server_version;
SELECT schemaname, count(*) AS tables
FROM pg_tables WHERE schemaname IN ('lab','dv')
GROUP BY schemaname ORDER BY schemaname;
