BEGIN ISOLATION LEVEL REPEATABLE READ;
SET LOCAL TIME ZONE 'Europe/Moscow';

-- Тестовые данные для одной работы из трёх этапов.
INSERT INTO lab.student VALUES ('S-17', 'Петрова Анна', '231-363');
INSERT INTO lab.teacher VALUES ('T-01', 'Орлов Илья');
INSERT INTO lab.practical VALUES
(1, 'Учёт выдачи книг', 'Создать таблицы и проверить запросы');
INSERT INTO lab.stage VALUES
('P1-A', 1, 1, 'Проектирование', 'Описать таблицы и ключи'),
('P1-B', 1, 2, 'Реализация', 'Создать таблицы и проверить запросы'),
('P1-C', 1, 3, 'Защита', 'Сдать отчёт и объяснить результаты');

-- Ошибка ожидаемого типа считается успешной проверкой.
DO $$
BEGIN
    BEGIN
        INSERT INTO lab.attempt
            (student_no, stage_code, try_no, staff_no, started_at)
        VALUES ('S-17','P1-B',1,'T-01','2026-03-16 09:55+03');
        RAISE EXCEPTION 'Допущен пропуск этапа';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '23514. Пропуск этапа отклонён';
    END;
    BEGIN
        INSERT INTO lab.attempt
            (student_no, stage_code, try_no, staff_no, started_at)
        VALUES ('S-17','P1-A',1,'T-99','2026-03-16 09:55+03');
        RAISE EXCEPTION 'Принят неизвестный преподаватель';
    EXCEPTION WHEN foreign_key_violation THEN
        RAISE NOTICE '23503. Неизвестный преподаватель отклонён';
    END;
    BEGIN
        INSERT INTO lab.attempt VALUES
        ('S-17','P1-A',1,'T-01','2026-03-16 10:00+03',
         '2026-03-16 09:59+03','Тест',NULL,NULL,NULL);
        RAISE EXCEPTION 'Допущена сдача до начала';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '23514. Сдача до начала отклонена';
    END;
END;
$$;

-- Снимки одного источника поступают в хронологическом порядке.
-- Параметр t задаёт учебное время наблюдения в хранилище.
CREATE FUNCTION pg_temp.load_keys(t timestamptz)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO dv.hub_student (student_no, loaded_at, src)
    SELECT student_no, t, 'lab.student' FROM lab.student
    ON CONFLICT (student_no) DO NOTHING;

    INSERT INTO dv.hub_teacher (staff_no, loaded_at, src)
    SELECT staff_no, t, 'lab.teacher' FROM lab.teacher
    ON CONFLICT (staff_no) DO NOTHING;

    INSERT INTO dv.hub_practical (work_no, loaded_at, src)
    SELECT work_no, t, 'lab.practical' FROM lab.practical
    ON CONFLICT (work_no) DO NOTHING;

    INSERT INTO dv.hub_stage (stage_code, loaded_at, src)
    SELECT stage_code, t, 'lab.stage' FROM lab.stage
    ON CONFLICT (stage_code) DO NOTHING;

    INSERT INTO dv.link_work_stage (work_id, stage_id, loaded_at, src)
    SELECT p.work_id, h.stage_id, t, 'lab.stage'
    FROM lab.stage s JOIN dv.hub_practical p USING (work_no)
    JOIN dv.hub_stage h USING (stage_code)
    ON CONFLICT (work_id, stage_id) DO NOTHING;

    INSERT INTO dv.link_attempt
        (student_id, stage_id, teacher_id, try_no, loaded_at, src)
    SELECT b.student_id, c.stage_id, d.teacher_id, a.try_no,
           t, 'lab.attempt'
    FROM lab.attempt a JOIN dv.hub_student b USING (student_no)
    JOIN dv.hub_stage c USING (stage_code)
    JOIN dv.hub_teacher d USING (staff_no)
    ON CONFLICT (student_id, stage_id, try_no) DO NOTHING;
END;
$$;

-- Загрузка спутников хабов. Для каждой строки проверяется
-- последняя версия того же родителя. Ключ уже есть в хабе.
CREATE FUNCTION pg_temp.load_details(t timestamptz)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO dv.sat_student
    SELECT h.student_id, t, 'lab.student',
           s.full_name, s.group_code
    FROM lab.student s JOIN dv.hub_student h USING (student_no)
    LEFT JOIN LATERAL (
        SELECT * FROM dv.sat_student x
        WHERE x.student_id = h.student_id
        ORDER BY x.loaded_at DESC LIMIT 1
    ) v ON true
    WHERE ROW(s.full_name, s.group_code) IS DISTINCT FROM
          ROW(v.full_name, v.group_code);

    INSERT INTO dv.sat_teacher
    SELECT h.teacher_id, t, 'lab.teacher',
           s.full_name
    FROM lab.teacher s JOIN dv.hub_teacher h USING (staff_no)
    LEFT JOIN LATERAL (
        SELECT * FROM dv.sat_teacher x
        WHERE x.teacher_id = h.teacher_id
        ORDER BY x.loaded_at DESC LIMIT 1
    ) v ON true
    WHERE s.full_name IS DISTINCT FROM v.full_name;

    INSERT INTO dv.sat_practical
    SELECT h.work_id, t, 'lab.practical',
           s.title, s.goal
    FROM lab.practical s JOIN dv.hub_practical h USING (work_no)
    LEFT JOIN LATERAL (
        SELECT * FROM dv.sat_practical x
        WHERE x.work_id = h.work_id
        ORDER BY x.loaded_at DESC LIMIT 1
    ) v ON true
    WHERE ROW(s.title, s.goal) IS DISTINCT FROM
          ROW(v.title, v.goal);

    INSERT INTO dv.sat_stage
    SELECT h.stage_id, t, 'lab.stage',
           s.step_no, s.title, s.task
    FROM lab.stage s JOIN dv.hub_stage h USING (stage_code)
    LEFT JOIN LATERAL (
        SELECT * FROM dv.sat_stage x
        WHERE x.stage_id = h.stage_id
        ORDER BY x.loaded_at DESC LIMIT 1
    ) v ON true
    WHERE ROW(s.step_no, s.title, s.task) IS DISTINCT FROM
          ROW(v.step_no, v.title, v.task);
END;
$$;

-- Сначала фиксируем ключи и описания, затем версии попыток.
CREATE FUNCTION pg_temp.load_snapshot(t timestamptz)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    PERFORM pg_temp.load_keys(t);
    PERFORM pg_temp.load_details(t);
    INSERT INTO dv.sat_attempt
    SELECT h.attempt_id, t, 'lab.attempt', s.started_at,
           s.sent_at, s.file_name, s.checked_at, s.verdict, s.feedback
    FROM lab.attempt s
    JOIN dv.hub_student b USING (student_no)
    JOIN dv.hub_stage c USING (stage_code)
    JOIN dv.link_attempt h ON h.student_id = b.student_id
        AND h.stage_id = c.stage_id AND h.try_no = s.try_no
    LEFT JOIN LATERAL (
        SELECT * FROM dv.sat_attempt x
        WHERE x.attempt_id = h.attempt_id
        ORDER BY x.loaded_at DESC LIMIT 1
    ) v ON true
    WHERE (s.started_at, s.sent_at, s.file_name, s.checked_at,
           s.verdict, s.feedback) IS DISTINCT FROM
          (v.started_at, v.sent_at, v.file_name, v.checked_at,
           v.verdict, v.feedback);
END;
$$;

-- Начало, сдача и проверка. Снимок через минуту после события.
CREATE FUNCTION pg_temp.run_try(
    stage text, n integer, t0 time, t1 time, t2 time,
    fname text, result text, note text DEFAULT NULL
) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    base date := DATE '2026-03-16';
BEGIN
    INSERT INTO lab.attempt
        (student_no, stage_code, try_no, staff_no, started_at)
    VALUES ('S-17', stage, n, 'T-01', base + t0);
    PERFORM pg_temp.load_snapshot(base + t0 + interval '1 minute');
    UPDATE lab.attempt SET sent_at = base + t1, file_name = fname
    WHERE student_no = 'S-17' AND stage_code = stage AND try_no = n;
    PERFORM pg_temp.load_snapshot(base + t1 + interval '1 minute');
    UPDATE lab.attempt SET checked_at = base + t2,
        verdict = result, feedback = note
    WHERE student_no = 'S-17' AND stage_code = stage AND try_no = n;
    PERFORM pg_temp.load_snapshot(base + t2 + interval '1 minute');
END;
$$;

-- Прохождение трёх этапов, включая повторную попытку P1-B.
SELECT pg_temp.run_try('P1-A',1,'10:00','10:12','10:15',
                       'Схема','pass');
SELECT pg_temp.run_try('P1-B',1,'10:20','10:35','10:40',
    'Код 1','revise','Добавить внешний ключ от выдачи к читателю');
SELECT pg_temp.run_try('P1-B',2,'10:42','10:52','10:55',
                       'Код 2','pass');
SELECT pg_temp.run_try('P1-C',1,'11:00','11:12','11:20',
                       'Отчёт','pass');

-- Дополнительная попытка после зачёта и подмена результата.
DO $$
BEGIN
    BEGIN
        INSERT INTO lab.attempt
            (student_no, stage_code, try_no, staff_no, started_at)
        VALUES ('S-17','P1-B',3,'T-01','2026-03-16 11:25+03');
        RAISE EXCEPTION 'Разрешена лишняя попытка';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '23514. Повтор после зачёта отклонён';
    END;
    BEGIN
        UPDATE lab.attempt SET verdict = 'pass'
        WHERE student_no = 'S-17' AND stage_code = 'P1-B'
              AND try_no = 1;
        RAISE EXCEPTION 'Разрешена подмена результата';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '23514. Подмена решения отклонена';
    END;
END;
$$;

SELECT stage_code, try_no, started_at::time, sent_at::time,
       checked_at::time, file_name, verdict
FROM lab.attempt ORDER BY started_at;

-- Повторная загрузка без изменений и история этапа P1-B.
SELECT count(*) AS versions_before FROM dv.sat_attempt;
SELECT pg_temp.load_snapshot('2026-03-16 11:30+03');
SELECT count(*) AS versions_after FROM dv.sat_attempt;
SELECT h.stage_code, l.try_no, s.loaded_at::time, s.file_name,
       coalesce(s.verdict, CASE WHEN s.sent_at IS NULL
                THEN 'в работе' ELSE 'на проверке' END) AS state
FROM dv.sat_attempt s JOIN dv.link_attempt l USING (attempt_id)
JOIN dv.hub_stage h USING (stage_id)
WHERE h.stage_code = 'P1-B' ORDER BY s.loaded_at;

-- Рассчитываем число зачтённых этапов.
CREATE TEMP VIEW progress AS
SELECT count(*) FILTER (WHERE EXISTS (
    SELECT 1 FROM lab.attempt a WHERE a.stage_code = s.stage_code
    AND a.student_no = 'S-17' AND a.verdict = 'pass'
)) AS passed
FROM lab.stage s WHERE s.work_no = 1;

-- Версии, известные к 10:53 по московскому времени.
CREATE TEMP VIEW at_1053 AS
SELECT DISTINCT ON (l.attempt_id)
       h.stage_code, l.try_no, s.file_name, s.verdict
FROM dv.sat_attempt s JOIN dv.link_attempt l USING (attempt_id)
JOIN dv.hub_stage h USING (stage_id)
WHERE s.loaded_at <= '2026-03-16 10:53+03'
ORDER BY l.attempt_id, s.loaded_at DESC;

-- Восстанавливаем десять полей для сравнения со схемой lab.
CREATE TEMP VIEW current_attempt AS
SELECT DISTINCT ON (l.attempt_id)
       b.student_no, h.stage_code, l.try_no, t.staff_no,
       s.started_at, s.sent_at, s.file_name, s.checked_at,
       s.verdict, s.feedback
FROM dv.sat_attempt s JOIN dv.link_attempt l USING (attempt_id)
JOIN dv.hub_student b USING (student_id)
JOIN dv.hub_stage h USING (stage_id)
JOIN dv.hub_teacher t USING (teacher_id)
ORDER BY l.attempt_id, s.loaded_at DESC;

CREATE TEMP VIEW differences AS
(TABLE lab.attempt EXCEPT ALL TABLE current_attempt)
UNION ALL
(TABLE current_attempt EXCEPT ALL TABLE lab.attempt);

CREATE TEMP VIEW totals AS
SELECT passed AS "Зачтено",
       (SELECT count(*) FROM lab.attempt) AS "Попыток",
       (SELECT count(*) FROM dv.sat_attempt) AS "Версий",
       (SELECT count(*) FROM differences) AS "Расхождений"
FROM progress;

SELECT * FROM at_1053 ORDER BY stage_code, try_no;
TABLE totals;
ROLLBACK;
