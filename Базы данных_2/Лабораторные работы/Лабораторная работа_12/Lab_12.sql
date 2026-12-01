select sys_context('USERENV', 'CON_NAME') as container_name from dual;
alter session set container = XEPDB1;

-- Задание 1-2
grant create trigger to PVRCORE;
grant create any trigger to PVRCORE;

create table PVR_MAIN (
    id number(5) primary key,
    name varchar2(50),
    value number(10)
);

begin
    for i in 1..10 loop
        insert into PVR_MAIN values (i, 'Строка ' || i, i * 100);
    end loop;
    commit;
end;
/

select * from PVR_MAIN;

-- Задание 3-4
create or replace trigger trg_before_stmt
before insert or update or delete on PVR_MAIN
begin
    dbms_output.put_line('Сработал trg_before_stmt (BEFORE STATEMENT)');
end;
/

insert into PVR_MAIN values (11, 'Тест', 1100);
update PVR_MAIN set name = 'Изменено' where id = 11;
delete from PVR_MAIN where id = 11;
rollback;

-- Задание 5
create or replace trigger trg_before_row
before insert or update or delete on PVR_MAIN
for each row
begin
    dbms_output.put_line('Сработал trg_before_row (BEFORE ROW)');
end;
/

-- Задание 6
create or replace trigger trg_before_row_pred
before insert or update or delete on PVR_MAIN
for each row
begin
    if inserting then
        dbms_output.put_line('Операция: INSERT');
    elsif updating then
        dbms_output.put_line('Операция: UPDATE');
    elsif deleting then
        dbms_output.put_line('Операция: DELETE');
    end if;
end;
/

-- Проверо4ка
insert into PVR_MAIN values (11, 'Тест', 1100);
update PVR_MAIN set name = 'Изменено' where id = 11;
delete from PVR_MAIN where id = 11;
rollback;

-- Задание 7
create or replace trigger trg_after_stmt
after insert or update or delete on PVR_MAIN
begin
    dbms_output.put_line('Сработал trg_after_stmt (AFTER STATEMENT)');
end;
/

-- Задание 8
create or replace trigger trg_after_row
after insert or update or delete on PVR_MAIN
for each row
begin
    dbms_output.put_line('Сработал trg_after_row (AFTER ROW)');
end;
/

-- Задание 9
create table PVR_AUDIT (
    OperationDate date,
    OperationType varchar2(10),    -- INSERT, UPDATE, DELETE
    TriggerName varchar2(50),
    Data varchar2(4000)            -- строка до и после
);

-- Задание 10
create or replace trigger trg_audit
after insert or update or delete on PVR_MAIN
for each row
declare
    v_operation varchar2(10);
    v_data varchar2(4000);
begin
    if inserting then
        v_operation := 'INSERT';
        v_data := 'Новая строка: ID=' || :new.id || ', Name=' || :new.name;
    elsif updating then
        v_operation := 'UPDATE';
        v_data := 'Было: ID=' || :old.id || ' | Стало: ID=' || :new.id;
    elsif deleting then
        v_operation := 'DELETE';
        v_data := 'Удалена строка: ID=' || :old.id;
    end if;
    
    -- Вставляем в PVR_AUDIT
    insert into PVR_AUDIT values (sysdate, v_operation, 'trg_audit', v_data);
end;
/

-- Проверо4ка
insert into PVR_MAIN values (11, 'Аудит', 1100);
update PVR_MAIN set name = 'Аудит2' where id = 11;
delete from PVR_MAIN where id = 11;
commit;

select * from PVR_AUDIT;

-- Задание 11
begin
    insert into PVR_MAIN values (1, 'Дубликат', 100);  -- id=1 уже есть
exception
    when others then
        dbms_output.put_line('Ошибка: ' || sqlerrm);
end;
/

select * from PVR_AUDIT;

-- Задание 12
create or replace trigger trg_no_drop
before drop on schema
begin
    if ora_dict_obj_name = 'PVR_MAIN' then
        raise_application_error(-20001, 'Удаление PVR_MAIN запрещено!');
    end if;
end;
/

drop table PVR_MAIN;

-- Задание 13
drop table PVR_AUDIT;

select trigger_name, status from user_triggers;

insert into PVR_MAIN values (100, 'Проверка', 1000);

alter trigger trg_audit compile;
select trigger_name, status from user_triggers where trigger_name = 'TRG_AUDIT';

-- Задание 14
-- 1. Создаем представление над таблицей PVR_MAIN
create or replace view PVR_MAIN_VIEW as
select id, name, value from PVR_MAIN;

-- 2. Создаем INSTEAD OF INSERT-триггер
create or replace trigger trg_instead_of
instead of insert on PVR_MAIN_VIEW
for each row
begin
    insert into PVR_MAIN (id, name, value)
    values (:new.id, :new.name, :new.value);
    
    dbms_output.put_line('INSTEAD OF INSERT: добавлена строка ID=' || :new.id);
end;
/

insert into PVR_MAIN_VIEW values (200, 'Через представление', 2000);
select * from PVR_MAIN where id = 200;

-- Задание 15
-- BEFORE STATEMENT
create or replace trigger t1_before_stmt
before insert on PVR_MAIN
begin
    dbms_output.put_line('1. BEFORE STATEMENT');
end;
/

-- BEFORE ROW
create or replace trigger t2_before_row
before insert on PVR_MAIN
for each row
begin
    dbms_output.put_line('2. BEFORE ROW');
end;
/

-- AFTER ROW
create or replace trigger t3_after_row
after insert on PVR_MAIN
for each row
begin
    dbms_output.put_line('3. AFTER ROW');
end;
/

-- AFTER STATEMENT
create or replace trigger t4_after_stmt
after insert on PVR_MAIN
begin
    dbms_output.put_line('4. AFTER STATEMENT');
end;
/

insert into PVR_MAIN values (300, 'Порядок', 3000);