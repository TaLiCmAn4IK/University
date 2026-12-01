select sys_context('USERENV', 'CON_NAME') as container_name from dual;
alter session set container = XEPDB1;

-- Задание 1
declare
    v_teacher_name teacher.teacher_name%type;
begin
    select teacher_name into v_teacher_name
    from teacher
    where teacher = 'T1';
    
    dbms_output.put_line('Имя преподавателя: ' || v_teacher_name);
end;
/

-- Задание 2
declare
    v_teacher_name teacher.teacher_name%type;
begin
    select teacher_name into v_teacher_name
    from teacher
    where pulpit = 'P1';
    
    dbms_output.put_line('Имя: ' || v_teacher_name);
exception
    when others then
        dbms_output.put_line('Ошибка: ' || sqlerrm);
        dbms_output.put_line('SQLCODE: ' || sqlcode);
end;
/

-- Задание 3
declare
    v_teacher_name teacher.teacher_name%type;
begin
    select teacher_name into v_teacher_name
    from teacher
    where pulpit = 'P1';
    
    dbms_output.put_line('Имя: ' || v_teacher_name);
exception
    when too_many_rows then
        dbms_output.put_line('Ошибка: возвращено больше одной строки!');
        dbms_output.put_line('SQLERRM: ' || sqlerrm);
end;
/

-- Задание 4 часть 1
declare
    v_teacher_name teacher.teacher_name%type;
begin
    select teacher_name into v_teacher_name
    from teacher
    where teacher = 'T99';  -- несуществующий код
    
    dbms_output.put_line('Имя: ' || v_teacher_name);
exception
    when no_data_found then
        dbms_output.put_line('Ошибка: данные не найдены!');
end;
/

-- часть 2
begin
    -- UPDATE, чтобы неявный курсор имел строки
    update teacher set teacher_name = teacher_name where pulpit = 'P1';
    
    dbms_output.put_line('SQL%ROWCOUNT = ' || sql%rowcount);
    
    if sql%found then
        dbms_output.put_line('SQL%FOUND = TRUE');
    end if;
    
    if sql%notfound then
        dbms_output.put_line('SQL%NOTFOUND = TRUE');
    end if;
end;
/

-- Задание 5
declare
    v_count number;
begin
    -- 1. UPDATE (изменяем данные)
    update teacher set teacher_name = 'Иванов И.И. (изменен)' where teacher = 'T1';
    v_count := sql%rowcount;
    dbms_output.put_line('Обновлено строк: ' || v_count);
    
    -- 2. COMMIT (сохраняем изменения)
    commit;
    dbms_output.put_line('COMMIT выполнен');
    
    -- Проверка: данные изменены?
    select teacher_name into v_count from teacher where teacher = 'T1';
end;
/

-- Демонстрация 
begin
    -- 1. UPDATE (изменяем данные)
    update teacher set teacher_name = 'Петров П.П. (изменен)' where teacher = 'T2';
    dbms_output.put_line('Обновлено строк: ' || sql%rowcount);
    
    -- 2. ROLLBACK (отменяем изменения)
    rollback;
    dbms_output.put_line('ROLLBACK выполнен — изменения отменены');
end;
/

-- Задание 6
begin
    -- Нарушение целостности: несуществующая кафедра
    update teacher set pulpit = 'P99' where teacher = 'T1';
    dbms_output.put_line('Обновлено строк: ' || sql%rowcount);
exception
    when others then
        dbms_output.put_line('Ошибка: ' || sqlerrm);
        dbms_output.put_line('SQLCODE: ' || sqlcode);
end;
/

-- Задание 7
-- INSERT + COMMIT
begin
    -- Вставляем новую аудиторию
    insert into auditorium values ('A99', 'Тестовая аудитория', 25, 'LECTURE');
    dbms_output.put_line('Вставлено строк: ' || sql%rowcount);
    
    -- COMMIT (сохраняем)
    commit;
    dbms_output.put_line('COMMIT выполнен');
end;
/

-- INSERT + ROLLBACK
begin
    -- Вставляем ещё одну аудиторию
    insert into auditorium values ('A98', 'Временная аудитория', 15, 'PRACTICE');
    dbms_output.put_line('Вставлено строк: ' || sql%rowcount);
    
    -- ROLLBACK (отменяем)
    rollback;
    dbms_output.put_line('ROLLBACK выполнен — вставка отменена');
end;
/

-- Задание 8
begin
    -- Нарушение целостности: несуществующий тип аудитории
    insert into auditorium values ('A97', 'Аудитория', 20, 'UNKNOWN_TYPE');
    dbms_output.put_line('Вставлено строк: ' || sql%rowcount);
exception
    when others then
        dbms_output.put_line('Ошибка: ' || sqlerrm);
        dbms_output.put_line('SQLCODE: ' || sqlcode);
end;
/
-- Задание 9
-- DELETE + COMMIT
begin
    -- Удаляем тестовую аудиторию
    delete from auditorium where auditorium = 'A99';
    dbms_output.put_line('Удалено строк: ' || sql%rowcount);
    
    -- COMMIT
    commit;
    dbms_output.put_line('COMMIT выполнен');
end;
/

-- DELETE + ROLLBACK
begin
    -- Удаляем преподавателя T3
    delete from teacher where teacher = 'T3';
    dbms_output.put_line('Удалено строк: ' || sql%rowcount);
    
    -- ROLLBACK
    rollback;
    dbms_output.put_line('ROLLBACK выполнен — удаление отменено');
end;
/

-- Задание 10
begin
    -- Нарушение целостности: удаляем кафедру, на которую есть ссылки
    delete from pulpit where pulpit = 'P1';
    dbms_output.put_line('Удалено строк: ' || sql%rowcount);
exception
    when others then
        dbms_output.put_line('Ошибка: ' || sqlerrm);
        dbms_output.put_line('SQLCODE: ' || sqlcode);
end;
/

-- Задание 11
declare
    -- Объявление явного курсора
    cursor c_teacher is
        select teacher, teacher_name, pulpit from teacher;
    
    -- Переменные с %TYPE
    v_teacher teacher.teacher%type;
    v_name    teacher.teacher_name%type;
    v_pulpit  teacher.pulpit%type;
begin
    open c_teacher;  -- Открываем курсор
    
    loop
        fetch c_teacher into v_teacher, v_name, v_pulpit;  -- Читаем строку
        exit when c_teacher%notfound;  -- Выход, если строк больше нет
        
        dbms_output.put_line('Код: ' || v_teacher || ' | Имя: ' || v_name || ' | Кафедра: ' || v_pulpit);
    end loop;
    
    close c_teacher;  -- Закрываем курсор
end;
/

-- Задание 12
declare
    cursor c_subject is
        select * from subject;
    
    -- Запись (RECORD) с %ROWTYPE
    v_subject_row subject%rowtype;
begin
    open c_subject;
    
    fetch c_subject into v_subject_row;  -- Первая строка
    
    while c_subject%found loop
        dbms_output.put_line('Код: ' || v_subject_row.subject || ' | Название: ' || v_subject_row.subject_name || ' | Кафедра: ' || v_subject_row.pulpit);
        
        fetch c_subject into v_subject_row;  -- Следующая строка
    end loop;
    
    close c_subject;
end;
/

-- Задание 13
declare
    cursor c_join is
        select p.pulpit_name, t.teacher_name
        from pulpit p
        join teacher t on p.pulpit = t.pulpit;
begin
    for rec in c_join loop
        dbms_output.put_line('Кафедра: ' || rec.pulpit_name || ' | Преподаватель: ' || rec.teacher_name);
    end loop;
end;
/

-- Задание 14
declare
    -- Курсор с параметрами (диапазон вместимости)
    cursor c_aud (p_min number, p_max number) is
        select auditorium, auditorium_name, auditorium_capacity
        from auditorium
        where auditorium_capacity between p_min and p_max;
begin
    dbms_output.put_line('--- Меньше 20 ---');
    -- Способ 1: FOR-цикл (автоматический)
    for rec in c_aud(0, 20) loop
        dbms_output.put_line(rec.auditorium || ': ' || rec.auditorium_name || ' (' || rec.auditorium_capacity || ')');
    end loop;
    
    dbms_output.put_line('--- 21-30 ---');
    -- Способ 2: LOOP + FETCH (ручной)
    declare
        v_aud auditorium.auditorium%type;
        v_name auditorium.auditorium_name%type;
        v_cap auditorium.auditorium_capacity%type;
    begin
        open c_aud(21, 30);
        loop
            fetch c_aud into v_aud, v_name, v_cap;
            exit when c_aud%notfound;
            dbms_output.put_line(v_aud || ': ' || v_name || ' (' || v_cap || ')');
        end loop;
        close c_aud;
    end;
    
    dbms_output.put_line('--- 31-60 ---');
    -- Способ 3: WHILE + FETCH
    declare
        v_aud auditorium.auditorium%type;
        v_name auditorium.auditorium_name%type;
        v_cap auditorium.auditorium_capacity%type;
    begin
        open c_aud(31, 60);
        fetch c_aud into v_aud, v_name, v_cap;
        while c_aud%found loop
            dbms_output.put_line(v_aud || ': ' || v_name || ' (' || v_cap || ')');
            fetch c_aud into v_aud, v_name, v_cap;
        end loop;
        close c_aud;
    end;
end;
/

-- Задание 15
declare
    -- Курсорная переменная
    v_refcur sys_refcursor;
    
    -- Переменные для чтения
    v_aud auditorium.auditorium%type;
    v_name auditorium.auditorium_name%type;
begin
    -- Открываем REF CURSOR с запросом (параметр — 'LECTURE')
    open v_refcur for
        select auditorium, auditorium_name
        from auditorium
        where auditorium_type = 'LECTURE';
    
    loop
        fetch v_refcur into v_aud, v_name;
        exit when v_refcur%notfound;
        dbms_output.put_line(v_aud || ': ' || v_name);
    end loop;
    
    close v_refcur;
end;
/

-- Задание 16
declare
    -- Курсор, возвращающий REF CURSOR
    cursor c_pulpit is
        select pulpit, pulpit_name from pulpit;
    
    v_refcur sys_refcursor;
    v_pulpit pulpit.pulpit%type;
    v_name pulpit.pulpit_name%type;
    v_teacher teacher.teacher_name%type;
begin
    open c_pulpit;
    loop
        fetch c_pulpit into v_pulpit, v_name;
        exit when c_pulpit%notfound;
        
        -- Курсорный подзапрос: для каждой кафедры — свои преподаватели
        open v_refcur for
            select teacher_name from teacher where pulpit = v_pulpit;
        
        dbms_output.put_line('Кафедра: ' || v_name);
        loop
            fetch v_refcur into v_teacher;
            exit when v_refcur%notfound;
            dbms_output.put_line('  - ' || v_teacher);
        end loop;
        close v_refcur;
    end loop;
    close c_pulpit;
end;
/

-- Задание 17
declare
    cursor c_aud is
        select auditorium, auditorium_capacity
        from auditorium
        where auditorium_capacity between 40 and 80
        for update;
begin
    for rec in c_aud loop
        update auditorium
        set auditorium_capacity = round(rec.auditorium_capacity * 0.9)
        where current of c_aud;
    end loop;
    commit;
    dbms_output.put_line('Вместимость уменьшена на 10%');
end;
/

-- Задание 18
declare
    cursor c_aud (p_min number, p_max number) is
        select auditorium from auditorium
        where auditorium_capacity between p_min and p_max
        for update;
    
    v_aud auditorium.auditorium%type;
begin
    open c_aud(0, 20);
    fetch c_aud into v_aud;
    while c_aud%found loop
        delete from auditorium where current of c_aud;
        fetch c_aud into v_aud;
    end loop;
    close c_aud;
    commit;
    dbms_output.put_line('Аудитории с вместимостью 0-20 удалены');
end;
/

-- Задание 19
declare
    v_rowid rowid;
    v_name  teacher.teacher_name%type;
begin
    -- Получаем ROWID строки
    select rowid, teacher_name into v_rowid, v_name
    from teacher where teacher = 'T1';
    
    dbms_output.put_line('ROWID: ' || v_rowid);
    dbms_output.put_line('Имя: ' || v_name);
    
    -- UPDATE по ROWID
    update teacher set teacher_name = 'Иванов (ROWID)' where rowid = v_rowid;
    dbms_output.put_line('UPDATE по ROWID выполнен');
    
    -- DELETE по ROWID (создадим временную строку)
    insert into teacher values ('T99', 'Временный', 'P1');
    commit;
    
    select rowid into v_rowid from teacher where teacher = 'T99';
    delete from teacher where rowid = v_rowid;
    dbms_output.put_line('DELETE по ROWID выполнен');
end;
/

-- Задание 20
declare
    cursor c_teacher is
        select teacher_name from teacher;
    
    v_counter number := 0;
begin
    for rec in c_teacher loop
        v_counter := v_counter + 1;
        
        dbms_output.put_line(v_counter || '. ' || rec.teacher_name);
        
        -- Каждые 3 строки — разделитель
        if mod(v_counter, 3) = 0 then
            dbms_output.put_line('---');
        end if;
    end loop;
end;
/