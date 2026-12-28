# Fortify SSC + SQL Server Setup Scripts for RHEL 9

Automated bash scripts to prepare Microsoft SQL Server (via Podman) and OpenText Fortify SSC (Java 21 + Tomcat 10.1) on Red Hat Enterprise Linux 9.

There are two variants for each component:

| Script | Use Case |
|--------|----------|
| `setup_mssql_ssc_podman_registered.sh` | SQL Server on **registered** RHEL (official repos) |
| `setup_mssql_ssc_podman_unregistered.sh` | SQL Server on **unregistered** RHEL (uses CentOS Stream 9 repos) |
| `setup_fortify_ssc_registered.sh` | Fortify SSC on **registered** RHEL |
| `setup_fortify_ssc_unregistered.sh` | Fortify SSC on **unregistered** RHEL (CentOS Stream repos) |

## Quick Start

1. Choose the correct scripts for your environment (registered vs unregistered).
2. **Database script**: Edit the `MSSQL_SA_PASSWORD` at the top before running.
3. Make executable and run with sudo:

```bash
chmod +x setup_*.sh
sudo ./setup_mssql_ssc_podman_*.sh
sudo ./setup_fortify_ssc_*.sh
```

## SSC Script Features

The SSC scripts are interactive and will prompt you for:

- SSC package download URL
- HTTP port (default 8080)
- Whether to enable HTTPS (and port + certificate paths)
- Optional database connectivity test
- Final confirmation before proceeding

After completion it reports the location of the `init.token` needed for the first-time SSC wizard.

## Notes

- Designed for RHEL 9.
- Database uses SQL Server 2022 in a Podman container with the required collation (`SQL_Latin1_General_CP1_CS_AS`).
- SSC uses OpenJDK 21 and Tomcat 10.1.40.
- For production, always use strong passwords and proper certificates.
- Unregistered scripts temporarily add CentOS Stream 9 repositories; you can remove them afterward.

## License

These scripts are provided as-is for lab and deployment assistance.
