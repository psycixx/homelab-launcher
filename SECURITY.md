# Security policy

## Distribution and verification

Download the application and installer only from the official [GitHub releases](https://github.com/psycixx/homelab-launcher/releases). The application and installer are unsigned. The source and release workflow are public, and the published release assets include SHA-256 digests. These are integrity checks, not Authenticode signatures.

For example, verify the installer in PowerShell:

```powershell
Get-FileHash -LiteralPath .\HomelabLauncher-Setup.exe -Algorithm SHA256
```

Compare the hash against the one listed in the official release's SHA256SUMS.txt or asset digest. If they differ, do not run the file.

The release workflow checks each distribution with Microsoft Defender Antivirus, using updated definitions and a report-only custom scan. A missing, failed, inconclusive or positive scan prevents publication. Review the public Actions logs for the specific build and hashes. The separately triggered release audit downloads and verifies the current published assets without executing them.

## Antivirus and SmartScreen

An unknown-publisher or reputation warning is not the same as a malware detection. SmartScreen or Smart App Control may still warn or block unsigned software even after a clean scan. Never disable protection or circumvent security policies to install this application.

If a security product reports a threat, stop installation and report the application version, affected file name, SHA-256, security product and exact detection name. The maintainer can investigate and submit a suspected false positive to [Microsoft Security Intelligence](https://www.microsoft.com/en-us/wdsi/filesubmission), choosing **Software developer**. Microsoft determines the outcome; a submission is not a guarantee of clearance.

## Reporting security issues

Use the repository's private vulnerability reporting feature if available, or open a GitHub issue with non-sensitive details and request a private contact channel. Do not publish exploit details, personal configuration files, hostnames, IP addresses, SSH keys, passwords, tokens or unredacted logs in public issues.

The project does not collect SSH credentials or upload user configuration. Update requests use GitHub's public HTTPS release API.
