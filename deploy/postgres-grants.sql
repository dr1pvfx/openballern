SELECT format('REVOKE ALL ON DATABASE %I FROM PUBLIC',current_database()) \gexec
SELECT format('GRANT CONNECT ON DATABASE %I TO openballern_app',current_database()) \gexec
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE,CREATE ON SCHEMA public TO openballern_owner;
GRANT USAGE ON SCHEMA public TO openballern_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO openballern_app;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA public TO openballern_app;
ALTER DEFAULT PRIVILEGES FOR ROLE openballern_owner IN SCHEMA public GRANT SELECT,INSERT,UPDATE,DELETE ON TABLES TO openballern_app;
ALTER DEFAULT PRIVILEGES FOR ROLE openballern_owner IN SCHEMA public GRANT USAGE ON SEQUENCES TO openballern_app;
