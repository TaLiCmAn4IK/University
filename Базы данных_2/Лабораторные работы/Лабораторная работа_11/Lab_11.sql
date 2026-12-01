select sys_context('USERENV', 'CON_NAME') as container_name from dual;
alter session set container = XEPDB1;

-- Задание 1
declare
    procedure GET_TEACHERS (PCODE teacher.pulpit%type) is
    begin
        dbms_output.put_line('--- Преподаватели кафедры: ' || PCODE || ' ---');
        for rec in (select teacher_name from teacher where pulpit = PCODE) loop
            dbms_output.put_line(rec.teacher_name);
        end loop;
    end GET_TEACHERS;
begin
    GET_TEACHERS('P1');
end;
/

-- Задание 2
declare
    function GET_NUM_TEACHERS (PCODE teacher.pulpit%type) return number is
        v_count number;
    begin
        select count(*) into v_count from teacher where pulpit = PCODE;
        return v_count;
    end GET_NUM_TEACHERS;
begin
    dbms_output.put_line('Количество преподавателей на кафедре P1: ' || GET_NUM_TEACHERS('P1'));
end;
/

-- Задание 3
declare
    procedure GET_TEACHERS (FCODE faculty.faculty%type) is
    begin
        dbms_output.put_line('--- Преподаватели факультета: ' || FCODE || ' ---');
        for rec in (
            select t.teacher_name
            from teacher t
            join pulpit p on t.pulpit = p.pulpit
            where p.faculty = FCODE
        ) loop
            dbms_output.put_line(rec.teacher_name);
        end loop;
    end GET_TEACHERS;
begin
    GET_TEACHERS('F1');
end;
/

-- Задание 4
declare
    procedure GET_SUBJECTS (PCODE subject.pulpit%type) is
    begin
        dbms_output.put_line('--- Дисциплины кафедры: ' || PCODE || ' ---');
        for rec in (select subject_name from subject where pulpit = PCODE) loop
            dbms_output.put_line(rec.subject_name);
        end loop;
    end GET_SUBJECTS;
begin
    GET_SUBJECTS('P1');
end;
/

-- Задание 5
declare
    function GET_NUM_TEACHERS (FCODE faculty.faculty%type) return number is
        v_count number;
    begin
        select count(*) into v_count
        from teacher t
        join pulpit p on t.pulpit = p.pulpit
        where p.faculty = FCODE;
        return v_count;
    end GET_NUM_TEACHERS;
begin
    dbms_output.put_line('Количество преподавателей на факультете F1: ' || GET_NUM_TEACHERS('F1'));
end;
/

-- Задание 6
declare
    function GET_NUM_SUBJECTS (PCODE subject.pulpit%type) return number is
        v_count number;
    begin
        select count(*) into v_count from subject where pulpit = PCODE;
        return v_count;
    end GET_NUM_SUBJECTS;
begin
    dbms_output.put_line('Количество дисциплин на кафедре P1: ' || GET_NUM_SUBJECTS('P1'));
end;
/

-- Задание 7
create or replace package TEACHERS as
    v_last_fcode faculty.faculty%type;
    procedure GET_TEACHERS (FCODE faculty.faculty%type);
    procedure GET_SUBJECTS (PCODE subject.pulpit%type);
    function GET_NUM_TEACHERS (FCODE faculty.faculty%type) return number;
    function GET_NUM_SUBJECTS (PCODE subject.pulpit%type) return number;
end TEACHERS;
/

create or replace package body TEACHERS as

    procedure GET_TEACHERS (FCODE faculty.faculty%type) as
    begin
        v_last_fcode := FCODE;
        dbms_output.put_line('--- Преподаватели факультета: ' || FCODE || ' ---');
        for rec in (
            select t.teacher_name
            from teacher t
            join pulpit p on t.pulpit = p.pulpit
            where p.faculty = FCODE
        ) loop
            dbms_output.put_line(rec.teacher_name);
        end loop;
    end GET_TEACHERS;

    procedure GET_SUBJECTS (PCODE subject.pulpit%type) as
    begin
        dbms_output.put_line('--- Дисциплины кафедры: ' || PCODE || ' ---');
        for rec in (select subject_name from subject where pulpit = PCODE) loop
            dbms_output.put_line(rec.subject_name);
        end loop;
    end GET_SUBJECTS;

    function GET_NUM_TEACHERS (FCODE faculty.faculty%type) return number as
        v_count number;
    begin
        select count(*) into v_count
        from teacher t
        join pulpit p on t.pulpit = p.pulpit
        where p.faculty = FCODE;
        return v_count;
    end GET_NUM_TEACHERS;

    function GET_NUM_SUBJECTS (PCODE subject.pulpit%type) return number as
        v_count number;
    begin
        select count(*) into v_count from subject where pulpit = PCODE;
        return v_count;
    end GET_NUM_SUBJECTS;

end TEACHERS;
/

begin
    -- Первый вызов: v_last_fcode станет 'F1'
    TEACHERS.GET_TEACHERS('F1');
    dbms_output.put_line('Последний факультет: ' || TEACHERS.v_last_fcode);

    -- Второй вызов: v_last_fcode станет 'F2'
    TEACHERS.GET_TEACHERS('F2');
    dbms_output.put_line('Последний факультет: ' || TEACHERS.v_last_fcode);

    -- Даже без вызова процедуры переменная доступна и хранит последнее значение
    dbms_output.put_line('Состояние сохранилось: ' || TEACHERS.v_last_fcode);
end;
/