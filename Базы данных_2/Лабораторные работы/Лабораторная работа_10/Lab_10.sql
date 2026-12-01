select sys_context('USERENV', 'CON_NAME') as container_name from dual;
alter session set container = XEPDB1;

-- Задание 1
alter table teacher add (birthday date, salary number(10, 2));

update teacher set birthday = date '1980-05-15', salary = 50000 where teacher = 'T1';
update teacher set birthday = date '2007-02-26', salary = 60000 where teacher = 'T2';
update teacher set birthday = date '2026-12-10', salary = 45000 where teacher = 'T3';
-- др в понедельник
update teacher set birthday = date '2026-11-09', salary = 99999 where teacher = 'T99';
commit;

select teacher, teacher_name, birthday, salary from teacher;

-- если я хочу кого то перевести на другую кафедру
update teacher set pulpit = 'P2' where teacher = 'T3';
commit;
select teacher, teacher_name, pulpit from teacher;

-- если я хочу кого то перевести на другой факультет
update pulpit set faculty = 'F1' where pulpit = 'P2';
commit;
select pulpit, pulpit_name, faculty from pulpit;

-- вывод факультетов
select faculty_name from faculty;

-- Обновляем имена 
update teacher set teacher_name = 'Смелов Владимир Владиславович' where teacher = 'T1';
update teacher set teacher_name = 'Потребко Вадим Русланович' where teacher = 'T2';
update teacher set teacher_name = 'Шатравко Герман Игоревич' where teacher = 'T3';
update teacher set teacher_name = 'Волов Артем Александрович' where teacher = 'T99';
commit;

SELECT teacher, teacher_name FROM teacher WHERE teacher IN ('T1', 'T2', 'T3', 'T99');

-- Задание 2
select teacher_name,
       -- Фамилия (от начала до первого пробела)
       substr(teacher_name, 1, instr(teacher_name, ' ') - 1) || ' ' ||
       -- Первая буква Имени (символ после первого пробела)
       substr(teacher_name, instr(teacher_name, ' ') + 1, 1) || '.' ||
       -- Первая буква Отчества (символ после второго пробела)
       substr(teacher_name, instr(teacher_name, ' ', 1, 2) + 1, 1) || '.'
       as short_name
from teacher;

-- Задание 3
select teacher_name, birthday,
       to_char(birthday, 'DAY') as day_of_week
from teacher
where to_char(birthday, 'D') = '1';  -- 1 = понедельник

-- Задание 4
create or replace view v_teacher_next_month as
select teacher_name, birthday
from teacher
where extract(month from birthday) = extract(month from add_months(sysdate, 1));

select * from v_teacher_next_month;

-- Задание 5
create or replace view v_teacher_by_month as
select extract(month from birthday) as month_num,
       count(*) as teacher_count
from teacher
where birthday is not null
group by extract(month from birthday)
order by month_num;

select * from v_teacher_by_month;

-- Задание 6
declare
    -- Курсор: преподаватели, у которых в следующем году юбилей
    cursor c_jubilee is
        select teacher_name, birthday,
               extract(year from sysdate) + 1 - extract(year from birthday) as age_next_year
        from teacher
        where birthday is not null
          and mod(extract(year from sysdate) + 1 - extract(year from birthday), 10) = 0;
    
    v_name teacher.teacher_name%type;
    v_birthday teacher.birthday%type;
    v_age number;
begin
    open c_jubilee;
    loop
        fetch c_jubilee into v_name, v_birthday, v_age;
        exit when c_jubilee%notfound;
        
        dbms_output.put_line('Преподаватель: ' || v_name || 
                             ' | Дата рождения: ' || to_char(v_birthday, 'DD.MM.YYYY') || 
                             ' | Возраст в следующем году: ' || v_age);
    end loop;
    close c_jubilee;
end;
/

-- Задание 7
declare
    -- Курсор: средняя зарплата по кафедрам
    cursor c_pulpit_salary is
        select p.pulpit_name, 
               floor(avg(t.salary)) as avg_salary
        from pulpit p
        join teacher t on p.pulpit = t.pulpit
        group by p.pulpit_name
        order by p.pulpit_name;
    
    v_pulpit_name pulpit.pulpit_name%type;
    v_avg_salary  number;
begin
    dbms_output.put_line('--- Средняя зарплата по кафедрам ---');
    
    -- 1. Средняя зарплата по кафедрам
    open c_pulpit_salary;
    loop
        fetch c_pulpit_salary into v_pulpit_name, v_avg_salary;
        exit when c_pulpit_salary%notfound;
        
        dbms_output.put_line('Кафедра: ' || v_pulpit_name || ' | Средняя зарплата: ' || v_avg_salary);
    end loop;
    close c_pulpit_salary;
    
    -- 2. Средняя зарплата по факультетам (итоговые значения)
    dbms_output.put_line('--- Средняя зарплата по факультетам ---');
    for rec in (
        select f.faculty_name, floor(avg(t.salary)) as avg_salary
        from faculty f
        join pulpit p on f.faculty = p.faculty
        join teacher t on p.pulpit = t.pulpit
        group by f.faculty_name
        order by f.faculty_name
    ) loop
        dbms_output.put_line('Факультет: ' || rec.faculty_name || ' | Средняя зарплата: ' || rec.avg_salary);
    end loop;
    
    -- 3. Средняя зарплата по всем факультетам (общий итог)
    dbms_output.put_line('--- Общий итог по всем факультетам ---');
    for rec in (
        select floor(avg(salary)) as avg_salary
        from teacher
        where salary is not null
    ) loop
        dbms_output.put_line('Средняя зарплата по всем: ' || rec.avg_salary);
    end loop;
end;
/

-- Задание 8
SET SERVEROUTPUT ON;

DECLARE
  -- 1. Создаем собственный тип записи для информации о работе (будет вложенным)
  TYPE t_work_info IS RECORD (
    pulpit  VARCHAR2(20),
    faculty VARCHAR2(20)
  );

  -- 2. Создаем основной тип записи, содержащий вложенную запись
  TYPE t_teacher_card IS RECORD (
    code      teacher.teacher%TYPE,
    full_name teacher.teacher_name%TYPE,
    work      t_work_info  --️ Вложенная запись
  );

  -- Объявляем две переменные нашего типа
  v_teacher_1 t_teacher_card;
  v_teacher_2 t_teacher_card;
BEGIN
  -- Получаем данные из таблицы в первую запись
  SELECT teacher, teacher_name
    INTO v_teacher_1.code, v_teacher_1.full_name
    FROM teacher
   WHERE teacher_name LIKE 'Смелов%';

  -- Заполняем поля вложенной записи (обращение через двойную точку)
  v_teacher_1.work.pulpit  := 'ИСиТ';
  v_teacher_1.work.faculty := 'ФИТ';

  -- 3. Демонстрируем операцию присвоения записей целиком
  v_teacher_2 := v_teacher_1;

  -- Изменяем значение во второй записи (доказываем независимость копии)
  v_teacher_2.work.pulpit := 'ПОИТ';

  -- Выводим обе записи
  DBMS_OUTPUT.PUT_LINE('--- Запись 1 (оригинал) ---');
  DBMS_OUTPUT.PUT_LINE('Код: ' || TRIM(v_teacher_1.code) || ', ФИО: ' || v_teacher_1.full_name);
  DBMS_OUTPUT.PUT_LINE('Факультет: ' || v_teacher_1.work.faculty || ', Кафедра: ' || v_teacher_1.work.pulpit);

  DBMS_OUTPUT.PUT_LINE('--- Запись 2 (после присвоения и правки) ---');
  DBMS_OUTPUT.PUT_LINE('Код: ' || TRIM(v_teacher_2.code) || ', ФИО: ' || v_teacher_2.full_name);
  DBMS_OUTPUT.PUT_LINE('Факультет: ' || v_teacher_2.work.faculty || ', Кафедра: ' || v_teacher_2.work.pulpit);
END;
/