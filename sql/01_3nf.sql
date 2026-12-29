-- База dbms_lab. Схема для дисциплины «СУБД».
BEGIN;
CREATE SCHEMA lab;

-- Номер зачётной книжки не меняется при переходе в другую группу.
CREATE TABLE lab.student (
    student_no text PRIMARY KEY CHECK (btrim(student_no) <> ''),
    full_name text NOT NULL CHECK (btrim(full_name) <> ''),
    group_code text NOT NULL CHECK (btrim(group_code) <> '')
);

-- Преподавателя определяет табельный номер.
CREATE TABLE lab.teacher (
    staff_no text PRIMARY KEY CHECK (btrim(staff_no) <> ''),
    full_name text NOT NULL CHECK (btrim(full_name) <> '')
);

-- Номера работ уникальны в пределах одной дисциплины.
CREATE TABLE lab.practical (
    work_no integer PRIMARY KEY CHECK (work_no > 0),
    title text NOT NULL CHECK (btrim(title) <> ''),
    goal text NOT NULL CHECK (btrim(goal) <> '')
);

-- Код этапа уникален во всём курсе, позиция — внутри работы.
CREATE TABLE lab.stage (
    stage_code text PRIMARY KEY CHECK (btrim(stage_code) <> ''),
    work_no integer NOT NULL REFERENCES lab.practical,
    step_no smallint NOT NULL CHECK (step_no > 0),
    title text NOT NULL CHECK (btrim(title) <> ''),
    task text NOT NULL CHECK (btrim(task) <> ''),
    UNIQUE (work_no, step_no)
);

-- Студент проходит этап под руководством одного преподавателя.
-- Исправленное решение образует отдельную попытку.
CREATE TABLE lab.attempt (
    student_no text REFERENCES lab.student,
    stage_code text REFERENCES lab.stage,
    try_no integer CHECK (try_no > 0),
    staff_no text NOT NULL REFERENCES lab.teacher,
    started_at timestamptz NOT NULL,
    sent_at timestamptz,
    file_name text,
    checked_at timestamptz,
    verdict text CHECK (verdict IN ('pass', 'revise')),
    feedback text,
    PRIMARY KEY (student_no, stage_code, try_no),
    -- Для сдачи нужны и файл, и время отправки.
    CHECK ((sent_at IS NULL) = (file_name IS NULL)),
    CHECK (btrim(file_name) <> '' AND sent_at >= started_at),
    -- Решение и время проверки указываются одновременно.
    CHECK ((checked_at IS NULL) = (verdict IS NULL)),
    CHECK (checked_at IS NULL OR
           (sent_at IS NOT NULL AND checked_at >= sent_at)),
    CHECK (feedback IS NULL OR
           (verdict IS NOT NULL AND btrim(feedback) <> '')),
    CHECK (verdict <> 'revise' OR feedback IS NOT NULL)
);

-- Нельзя подменить участника, готовый файл или итог проверки.
CREATE FUNCTION lab.keep_attempt() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' OR OLD.verdict IS NOT NULL OR
       (OLD.student_no, OLD.stage_code, OLD.try_no, OLD.staff_no,
        OLD.started_at) IS DISTINCT FROM
       (NEW.student_no, NEW.stage_code, NEW.try_no, NEW.staff_no,
        NEW.started_at) OR
       (OLD.sent_at IS NOT NULL AND
        (OLD.sent_at, OLD.file_name) IS DISTINCT FROM
        (NEW.sent_at, NEW.file_name)) THEN
        RAISE EXCEPTION 'Изменение попытки запрещено'
            USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER keep_attempt BEFORE UPDATE OR DELETE ON lab.attempt
FOR EACH ROW EXECUTE FUNCTION lab.keep_attempt();

-- Следующий этап доступен после зачёта всех предыдущих.
-- Повтор разрешён только после возврата на доработку.
CREATE FUNCTION lab.check_order() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM lab.stage cur
        JOIN lab.stage prev ON prev.work_no = cur.work_no
                           AND prev.step_no < cur.step_no
        WHERE cur.stage_code = NEW.stage_code
          AND NOT EXISTS (
              SELECT 1 FROM lab.attempt a
              WHERE a.student_no = NEW.student_no
                AND a.stage_code = prev.stage_code
                AND a.verdict = 'pass'
                AND a.checked_at <= NEW.started_at
          )
    ) THEN
        RAISE EXCEPTION 'Не зачтены предыдущие этапы'
            USING ERRCODE = '23514';
    END IF;

    IF NEW.try_no > 1 AND NOT EXISTS (
        SELECT 1 FROM lab.attempt a
        WHERE a.student_no = NEW.student_no
          AND a.stage_code = NEW.stage_code
          AND a.try_no = NEW.try_no - 1
          AND a.verdict = 'revise'
          AND a.checked_at <= NEW.started_at
    ) THEN
        RAISE EXCEPTION 'Нет предыдущей попытки с замечаниями'
            USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER check_order BEFORE INSERT ON lab.attempt
FOR EACH ROW EXECUTE FUNCTION lab.check_order();

CREATE INDEX ON lab.attempt (stage_code);
CREATE INDEX ON lab.attempt (staff_no);
COMMIT;
