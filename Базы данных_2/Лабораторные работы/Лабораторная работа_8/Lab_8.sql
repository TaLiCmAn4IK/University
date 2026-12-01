select sys_context('USERENV', 'CON_NAME') as container_name from dual;
alter session set container = FREEPDB1;

-- 1. AUDITORIUM_TYPE
create table AUDITORIUM_TYPE (
    AUDITORIUM_TYPE varchar2(20) primary key,
    AUDITORIUM_TYPENAME varchar2(50)
);

-- 2. AUDITORIUM
create table AUDITORIUM (
    AUDITORIUM varchar2(20) primary key,
    AUDITORIUM_NAME varchar2(50),
    AUDITORIUM_CAPACITY number(5),
    AUDITORIUM_TYPE varchar2(20),
    constraint fk_aud_type foreign key (AUDITORIUM_TYPE) references AUDITORIUM_TYPE(AUDITORIUM_TYPE)
);

-- 3. FACULTY
create table FACULTY (
    FACULTY varchar2(20) primary key,
    FACULTY_NAME varchar2(50)
);

-- 4. PULPIT
create table PULPIT (
    PULPIT varchar2(20) primary key,
    PULPIT_NAME varchar2(50),
    FACULTY varchar2(20),
    constraint fk_pulpit_faculty foreign key (FACULTY) references FACULTY(FACULTY)
);

-- 5. TEACHER
create table TEACHER (
    TEACHER varchar2(20) primary key,
    TEACHER_NAME varchar2(50),
    PULPIT varchar2(20),
    constraint fk_teacher_pulpit foreign key (PULPIT) references PULPIT(PULPIT)
);

-- 6. SUBJECT
create table SUBJECT (
    SUBJECT varchar2(20) primary key,
    SUBJECT_NAME varchar2(50),
    PULPIT varchar2(20),
    constraint fk_subject_pulpit foreign key (PULPIT) references PULPIT(PULPIT)
);

-- Заполнение данными
-- AUDITORIUM_TYPE
insert into AUDITORIUM_TYPE values ('LECTURE', 'Лекционная');
insert into AUDITORIUM_TYPE values ('PRACTICE', 'Практическая');
insert into AUDITORIUM_TYPE values ('LAB', 'Лабораторная');

-- FACULTY
insert into FACULTY values ('F1', 'Факультет информатики');
insert into FACULTY values ('F2', 'Факультет математики');

-- AUDITORIUM
insert into AUDITORIUM values ('A1', 'Аудитория 1', 30, 'LECTURE');
insert into AUDITORIUM values ('A2', 'Аудитория 2', 20, 'PRACTICE');

-- PULPIT
insert into PULPIT values ('P1', 'Кафедра программирования', 'F1');
insert into PULPIT values ('P2', 'Кафедра математики', 'F2');

-- TEACHER
insert into TEACHER values ('T1', 'Иванов И.И.', 'P1');
insert into TEACHER values ('T2', 'Петров П.П.', 'P2');

-- SUBJECT
insert into SUBJECT values ('S1', 'Базы данных', 'P1');
insert into SUBJECT values ('S2', 'Математика', 'P2');

commit;

select * from AUDITORIUM_TYPE;
select * from FACULTY;
select * from PULPIT;

-- Задание 1
begin
    null; 
end;
/

-- Задание 2 
begin
    dbms_output.put_line('Hello World!');
end;
/

-- Задание 3
declare
    v_code number;
    v_msg  varchar2(200);
begin
    -- Намеренно вызываем ошибку
    declare
        x number;
    begin
        x := 1 / 0;
    exception
        when others then
            v_code := sqlcode;
            v_msg  := sqlerrm;
            dbms_output.put_line('SQLCODE: ' || v_code);
            dbms_output.put_line('SQLERRM: ' || v_msg);
    end;
end;
/

-- Задание 4
declare
    v_outer_msg varchar2(200) := 'Внешний блок';
begin
    dbms_output.put_line('Начало внешнего блока');
    
    -- Вложенный блок
    declare
        v_inner_msg varchar2(200) := 'Внутренний блок';
    begin
        dbms_output.put_line('Начало внутреннего блока');
        
        -- Намеренная ошибка
        declare
            x number;
        begin
            x := 1 / 0;
        end;
        
        dbms_output.put_line('Это не выполнится');
    exception
        when others then
            dbms_output.put_line('Исключение во внутреннем блоке: ' || sqlerrm);
            -- Пробрасываем исключение во внешний блок
            raise;
    end;
    
    dbms_output.put_line('Это не выполнится (внешний)');
exception
    when others then
        dbms_output.put_line('Исключение во внешнем блоке: ' || sqlerrm);
end;
/

-- Задание 5
alter session set plsql_warnings = 'ENABLE:ALL'; -- вкл все предупреждени

create or replace procedure PVR_WARN_TEST3 as
begin
    return;           -- Выход из процедуры
    dbms_output.put_line('Этот код никогда не выполнится'); -- Недостижимый код
end;
/

select line, position, text 
from user_errors 
where name = 'PVR_WARN_TEST3';

-- Задание 6
select keyword, reserved, res_type
from v$reserved_words
where reserved = 'Y'
order by keyword;

-- Задание 7
select keyword, reserved, res_type
from v$reserved_words
where reserved = 'Y'
and length(keyword) > 1
order by keyword;

-- Задание 8
select name, value
from v$parameter
where name like '%plsql%'
order by name;

-- Задание 9
declare
    v_num1 number := 10;     
    v_num2 number := 20; 
    v_num3 number;            
begin
    v_num3 := v_num1 + v_num2;
    
    dbms_output.put_line('v_num1 = ' || v_num1);
    dbms_output.put_line('v_num2 = ' || v_num2);
    dbms_output.put_line('v_num3 = v_num1 + v_num2 = ' || v_num3);
end;
/

-- Задание 10
declare
    v_a number := 10;
    v_b number := 3;
begin
    dbms_output.put_line('Сложение: ' || v_a || ' + ' || v_b || ' = ' || (v_a + v_b));
    dbms_output.put_line('Вычитание: ' || v_a || ' - ' || v_b || ' = ' || (v_a - v_b));
    dbms_output.put_line('Умножение: ' || v_a || ' * ' || v_b || ' = ' || (v_a * v_b));
    dbms_output.put_line('Деление: ' || v_a || ' / ' || v_b || ' = ' || (v_a / v_b));
    dbms_output.put_line('Остаток: MOD(' || v_a || ', ' || v_b || ') = ' || MOD(v_a, v_b));
end;
/

-- Задание 12
declare
    v_fix1 number(5, 2) := 123.45;    
    v_fix2 number(5, 2) := 67.89;
begin
    dbms_output.put_line('v_fix1 = ' || v_fix1);
    dbms_output.put_line('v_fix2 = ' || v_fix2);
    dbms_output.put_line('Сумма = ' || (v_fix1 + v_fix2));
end;
/

-- Задание 13
declare
    v_neg1 number(3, -1) := 123;  
    v_neg2 number(3, -2) := 456;   
begin
    dbms_output.put_line('v_neg1 (3, -1) = ' || v_neg1);
    dbms_output.put_line('v_neg2 (3, -2) = ' || v_neg2);
end;
/

-- Задание 14
declare
    v_float binary_float := 3.14;
begin
    dbms_output.put_line('v_float = ' || v_float);
end;
/

-- Задание 15
declare
    v_double binary_double := 3.14159265358979;
begin
    dbms_output.put_line('v_double = ' || v_double);
end;
/

-- Задание 16
declare
    v_e1 number := 1.23E2;   -- 1.23 * 10^2 = 123
    v_e2 number := 4.56E-3;  -- 4.56 * 10^-3 = 0.00456
begin
    dbms_output.put_line('v_e1 = ' || v_e1);
    dbms_output.put_line('v_e2 = ' || v_e2);
end;
/

-- Задание 17
declare
    v_bool1 boolean := true;
    v_bool2 boolean := false;
begin
    if v_bool1 then
        dbms_output.put_line('v_bool1 = TRUE');
    end if;
    
    if not v_bool2 then
        dbms_output.put_line('v_bool2 = FALSE');
    end if;
end;
/

-- Задание 18
declare
    c_varchar constant varchar2(20) := 'Привет';
    c_char    constant char(10)     := 'Мир';
    c_number  constant number       := 100;
begin
    dbms_output.put_line('c_varchar = ' || c_varchar);
    dbms_output.put_line('c_char = ' || c_char);
    dbms_output.put_line('c_number = ' || c_number);
    
    --c_number := 200;
end;
/

-- Задание 19
declare
    v_teacher_name teacher.teacher_name%type;  -- тип как у столбца
begin
    select teacher_name into v_teacher_name
    from teacher
    where teacher = 'T1';
    
    dbms_output.put_line('Имя преподавателя: ' || v_teacher_name);
end;
/

-- Задание 20
declare
    v_teacher_row teacher%rowtype;  -- вся строка таблицы teacher
begin
    select * into v_teacher_row
    from teacher
    where teacher = 'T1';
    
    dbms_output.put_line('Код: ' || v_teacher_row.teacher);
    dbms_output.put_line('Имя: ' || v_teacher_row.teacher_name);
    dbms_output.put_line('Кафедра: ' || v_teacher_row.pulpit);
end;
/

-- Задание 21
declare
    v_num number := 15;
begin
    -- IF ... THEN
    if v_num > 10 then
        dbms_output.put_line('IF: v_num > 10');
    end if;
    
    -- IF ... THEN ... ELSE
    if v_num > 20 then
        dbms_output.put_line('IF-ELSE: v_num > 20');
    else
        dbms_output.put_line('IF-ELSE: v_num <= 20');
    end if;
    
    -- IF ... THEN ... ELSIF ... ELSE
    if v_num > 20 then
        dbms_output.put_line('IF-ELSIF: v_num > 20');
    elsif v_num > 10 then
        dbms_output.put_line('IF-ELSIF: 10 < v_num <= 20');
    else
        dbms_output.put_line('IF-ELSIF: v_num <= 10');
    end if;
end;
/

-- Задание 22
declare
    v_a number := 10;
    v_b number := 5;
begin
    if v_a > 0 then
        if v_b > 0 then
            dbms_output.put_line('Оба числа положительные');
        else
            dbms_output.put_line('v_a положительное, v_b отрицательное');
        end if;
    else
        dbms_output.put_line('v_a отрицательное');
    end if;
end;
/

-- Задание 23 CASE
declare
    v_day number := 3;
    v_day_name varchar2(20);
begin
    case v_day
        when 1 then v_day_name := 'Понедельник';
        when 2 then v_day_name := 'Вторник';
        when 3 then v_day_name := 'Среда';
        when 4 then v_day_name := 'Четверг';
        when 5 then v_day_name := 'Пятница';
        else v_day_name := 'Выходной';
    end case;
    
    dbms_output.put_line('День недели: ' || v_day_name);
end;
/

-- Задание 24 LOOP
declare
    v_counter number := 1;
begin
    loop
        dbms_output.put_line('Итерация: ' || v_counter);
        v_counter := v_counter + 1;
        exit when v_counter > 5;
    end loop;
    
    dbms_output.put_line('Цикл завершен');
end;
/

-- Задание 25
declare
    v_counter number := 1;
begin
    while v_counter <= 5 loop
        dbms_output.put_line('Итерация: ' || v_counter);
        v_counter := v_counter + 1;
    end loop;
    
    dbms_output.put_line('Цикл WHILE завершен');
end;
/

-- Задание 26
begin
    for i in 1..5 loop
        dbms_output.put_line('Итерация: ' || i);
    end loop;
    
    dbms_output.put_line('Цикл FOR завершен');
end;
/