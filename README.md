# Fortify SSC + SQL Server + ScanCentral SAST Setup Scripts for RHEL 9

Automated bash scripts to prepare Microsoft SQL Server (via Podman), OpenText Fortify SSC (Java 21 + Tomcat 10.1), and ScanCentral SAST Controller on Red Hat Enterprise Linux 9.

## Scripts

| Script | Use Case |
|--------|----------|
| `setup_mssql_ssc_podman_registered.sh` | SQL Server on **registered** RHEL |
| `setup_mssql_ssc_podman_unregistered.sh` | SQL Server on **unregistered** RHEL (CentOS Stream repos) |
| `setup_fortify_ssc_registered.sh` | Fortify SSC on **registered** RHEL (includes HTTPS) |
| `setup_fortify_ssc_unregistered.sh` | Fortify SSC on **unregistered** RHEL (includes HTTPS) |
| `setup_scancentral_sast.sh` | ScanCentral SAST Controller (3 modes + HTTPS) |

## HTTPS Support

All SSC and ScanCentral scripts support optional HTTPS configuration:
- Interactive prompts for certificate/key paths or self-signed generation
- Adds SSL connector to Tomcat `server.xml`
- ScanCentral warns and asks for confirmation when sharing a Tomcat instance with SSC

## Quick Start

1. Choose the correct scripts for your environment.
2. Provide passwords/tokens interactively or edit defaults.
3. Run with sudo:

```bash
chmod +x setup_*.sh
sudo ./setup_mssql_ssc_podman_*.sh
sudo ./setup_fortify_ssc_*.sh
sudo ./setup_scancentral_sast.sh
```

## ScanCentral Deployment Modes

1. Separate server (installs Java + Tomcat from scratch)
2. Same server, same Tomcat as SSC (shared HTTPS warning)
3. Same server, different Tomcat instance

## Notes

- Designed for RHEL 9.
- Database uses SQL Server 2022 with required collation (`SQL_Latin1_General_CP1_CS_AS`).
- For production, use strong passwords and proper certificates.
- Unregistered scripts temporarily add CentOS Stream 9 repositories.

These scripts are provided as-is for lab and deployment assistance.
