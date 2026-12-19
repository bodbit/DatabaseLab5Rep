# Лабораторна робота № 5. Адміністрування БД: облікові записи, логування, резервні копії, реплікація

Автор: Капітула Богдан Вячеславович  
Група: КІ-251

## Про стенд
Стенд розгорнуто та налаштовано на двх серверах на базі СУБД MySQL 8.0 та Docker:
- Головний сервер BKdb_primary з портом 127.0.0.1:3307 і @@server_id 1
- Вторинний BKdb_replica з портом 127.0.0.1:3308 і @@server_id 2

## Інструкція для запуску стенду
    cp .env.example .env
    docker compose up -d 
    docker compose ps           # обидва контейнери мають перейти у статус healthy
Робота проводилася у WSL, тому рекомендується працювати саме в **WSL / Linux**, бо PowerShell псує кодування UTF-8

# Реалізовано

## Облікові записи, ролі та права доступу
Ролі: app_rw (SELECT, INSERT, UPDATE, DELETE) та reporting_ro (SELECT)  
Користувачі: app_user (блокування після 3 невдалих входів на 1 день), report_user (ротація пароля кожні 90 днів), backup_user (мінімальні права для mysqldump), repl (REPLICATION SLAVE ON)

#### Розблокування app_user після перевірки блокування (ERROR 3955):
    docker compose exec primary sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD" -e "ALTER USER \"app_user\"@\"%\" ACCOUNT UNLOCK;"'

## Журнали
Журнал повільних запитів (slow.log): увімкнений у conf/primary.cnf (slow_query_log = ON, long_query_time = 0.5).  
Перевірявся запитом із SLEEP та аналізом плану виконання через EXPLAIN до і після створення індексу.  
Загальний журнал (general.log): вмикається лише тимчасово (SET GLOBAL general_log = ON / OFF), оскільки створює значне дискове навантаження та записує всі з'єднання й запити.  
Бінарний журнал (binlog): фіксує зміни даних і схеми разом із метаданими транзакцій та GTID, забезпечуючи PITR і реплікацію.  

## Резервна копія: скрипт, ротація, перевірка
    bash scripts/backup.sh
    ls -la backups/
    bash scripts/verify_backup.sh

scripts/backup.sh створює стиснений дамп backups/streamingdb_YYYY-MM-DD_HHMMSS.sql.gz від імені backup_user із параметрами --single-transaction --routines --triggers --events --source-data=2 --set-gtid-purged=OFF, перевіряє архів (gzip -t) і видаляє файли старші за KEEP_DAYS
scripts/verify_backup.sh відновлює архів у тимчасову базу, звіряє кількість рядків по таблицях і видаляє тимчасову БД.

## Відновлення на момент часу (PITR)
Створюється резервна копія та визначаються координати бінарного журналу (CHANGE MASTER TO ...).  
Виконуються легітимні операції INSERT та UPDATE у таблиці WatchHistory, після чого моделюється помилкове DELETE FROM WatchHistory;.  
Через SHOW BINLOG EVENTS визначається межа відновлення безпосередньо перед аварійною транзакцією Delete_rows.  
База відновлюється з архіву з подальшим застосуванням подій бінарного журналу до точки зупинки, після чого перевіряється цілісність рядків у WatchHistory.  

## Реплікація primary → replica
### Початкове завантаження репліки
    docker compose exec replica sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD" -e "RESET MASTER"'
    docker compose exec replica sh -c 'mysqldump -hprimary -uroot -p"$MYSQL_ROOT_PASSWORD" \
    --single-transaction --routines --triggers --events --databases streamingdb \
    | mysql -uroot -p"$MYSQL_ROOT_PASSWORD"'

### Підключення за GTID (sql/02_replication.sql)
    docker compose exec -T replica sh -c 'mysql -uroot -p"$MYSQL_ROOT_PASSWORD"' < sql/02_replication.sql

У SHOW REPLICA STATUS\G перевіряються Replica_IO_Running: Yes, Replica_SQL_Running: Yes, Seconds_Behind_Source: 0 та відсутність помилок

### Перевірка сценаріїв та @@gtid_executed
а–б: INSERT на primary та створення користувача viewer реплікуються на replica   
в–г: спроби запису на replica від root (--super-read-only) та viewer (--read-only) завершуються ERROR 1290   
д: після STOP REPLICA зміни на primary накопичуються і застосовуються на replica після START REPLICA   
е: DELETE на primary видаляє запис і на replica — це доводить, що реплікація не замінює резервні копії, оскільки помилкові/деструктивні зміни також реплікуються.