-- NightBite Course Work
-- 07_separate_dwh_fdw.sql  (optional: "separate databases" deployment, see README)
-- Makes the OLAP/DWH a separate PostgreSQL DATABASE (nightbite_dwh) while the OLTP stays in
-- nightbite_oltp. The DWH reads OLTP tables through postgres_fdw: the OLTP schema nb_oltp is
-- imported into the DWH as FOREIGN tables with the same names, so 03_create_olap.sql,
-- 04_etl_oltp_to_olap.sql, 06_queries_olap.sql and tests/assert_consistency.sql run unchanged.
--
-- Run in the DWH database (password is passed on the command line, it is NOT stored in the repo):
--   psql -v ON_ERROR_STOP=1 -d nightbite_dwh -v oltp_host=localhost -v oltp_port=5432 \
--        -v oltp_db=nightbite_oltp -v oltp_user=postgres -v oltp_password=... \
--        -f scripts/07_separate_dwh_fdw.sql
-- Run it BEFORE 03 and 04 in the DWH database. The password is kept by PostgreSQL in the user mapping
-- of nightbite_dwh (system catalog), not in any file of the repository.

CREATE EXTENSION IF NOT EXISTS postgres_fdw;

DROP SERVER IF EXISTS nightbite_oltp_srv CASCADE;
CREATE SERVER nightbite_oltp_srv FOREIGN DATA WRAPPER postgres_fdw
    OPTIONS (host :'oltp_host', port :'oltp_port', dbname :'oltp_db');

CREATE USER MAPPING FOR CURRENT_USER SERVER nightbite_oltp_srv
    OPTIONS (user :'oltp_user', password :'oltp_password');

-- Read-only mirror of the OLTP tables (no data is copied, queries go to the OLTP database).
DROP SCHEMA IF EXISTS nb_oltp CASCADE;
CREATE SCHEMA nb_oltp;
IMPORT FOREIGN SCHEMA nb_oltp FROM SERVER nightbite_oltp_srv INTO nb_oltp;
