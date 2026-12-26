# Running Famio for other families: rights and duties

As of: 26 December 2026 · [Deutsch](betrieb-fuer-andere.md) · [Español](betrieb-fuer-andere.es.md)

This is a translation of the German version. If the two differ, the German
version applies.

Famio is made for your own family on your own server. Whoever runs a server for
other families, even free of charge and only for friends, takes on
responsibility for their data: health, children, locations, messages, finances.
This page sums up what that means.

It is guidance and **not legal advice**. It is based on the General Data
Protection Regulation (GDPR). What applies only in Germany is marked as such.
Switzerland and countries outside the EU have laws of their own. When in doubt,
get professional advice before the first other family.

## The essentials

- **One server per family.** Famio knows exactly one family per server. Two
  families on the same server would see each other's data.
- **The operator can read everything.** The encryption protects disks and
  backups from thieves, not from the person who runs the server.
- **The duties of the GDPR usually apply to private individuals too** when they
  provide a server for others.
- **Noncommercial only.** The [licence](../LICENSE) does not allow more.

## Who this applies to

Whoever runs Famio only for their own family usually falls under the household
exemption: the regulation does not apply to purely personal or household
activities ([Art. 2 GDPR](https://dsgvo-gesetz.de/art-2-dsgvo/)). According to
[recital 18](https://dsgvo-gesetz.de/erwaegungsgruende/nr-18/), it does not
cover those who provide others with the means for them.

Whether a close circle of friends still falls under it is uncertain. So plan
with the duties on this page, even without money and without a public offer.
Famio is not intended for a public offer.

## What the operator can do technically

The families must know this before they enter data:

- The operator can read the database, files and backups, because they hold the
  key.
- In the system's log they see the audit log with names, for example new
  devices, changed rights or SOS alarms raised.
- They can change the server, switch it off or lose it.

A family that does not want this is better off running its own server, or using
the app on one device only with "Start without a server".

## Technical minimum requirements

[Art. 32 GDPR](https://dsgvo-gesetz.de/art-32-dsgvo/) requires protection that
fits the risk. For health and children's data this includes at least:

- **Separation:** a server of its own per family in its own container or
  virtual machine, with its own database, key, address and backups.
- **Its own network:** a family's administrators can enter connections to other
  services, also to addresses in the server's network. A server for others
  therefore belongs in a network without access to your own home network.
- **Encrypted connections:** offer HTTPS only, leave `FAMIO_REQUIRE_TLS`
  switched on and enter exactly your own proxy in `FAMIO_TRUSTED_PROXIES`.
- **Keep the key apart:** put `FAMIO_KEY_FILE` neither in the data folder nor in
  the same backup as the data.
- **Stay up to date:** install updates of Famio, the operating system and the
  proxy promptly.
- **Backups:** check them regularly and practise restoring them.
- **No account of your own:** the operator passes on the setup code, and the
  family creates its administrator itself. Require two-factor sign-in for all
  adults.
- **Keep it lean:** hide areas that are not needed under Server administration →
  Areas, above all the location. Keep logs only briefly.

## Duties

| Duty | What to do |
|---|---|
| Clarify the roles | Settle what the operator is responsible for themselves (such as contact details and logs) and where they work on behalf of the family. The other duties depend on this. |
| Legal basis (Art. 6 and [9 GDPR](https://dsgvo-gesetz.de/art-9-dsgvo/)) | Health data needs a special basis, usually explicit consent. Also clarify what applies to people without an account of their own, such as grandparents or babysitters. |
| Inform ([Art. 13 GDPR](https://dsgvo-gesetz.de/art-13-dsgvo/)) | Say before use: who runs the server, how to reach them, which data is stored for what and how long, who receives it, which rights there are. The [privacy information](datenschutz.en.md) can be the starting point, with your own contact added. |
| Contract with every family ([Art. 28 GDPR](https://dsgvo-gesetz.de/art-28-dsgvo/)) | If the operator works on the family's behalf, a written contract is needed, electronic form included: purpose, kinds of data, protective measures, further service providers, deletion at the end. |
| Data protection impact assessment ([Art. 35 GDPR](https://dsgvo-gesetz.de/art-35-dsgvo/)) | Assess risks and protective measures in writing before you start. The German [list of the supervisory authorities](https://www.datenschutzkonferenz-online.de/media/ah/20181017_ah_DSK_DSFA_Muss-Liste_Version_1.1_Deutsch.pdf) names it under no. 16 for health data from mobile apps held in a central place, even if the processing is not large in scale. |
| Data protection officer (Germany only) | Under [§ 38 BDSG](https://www.gesetze-im-internet.de/bdsg_2018/__38.html) required regardless of the number of people as soon as an impact assessment is mandatory. A change is planned but not yet passed (as of December 2026). |
| Keep records ([Art. 30 GDPR](https://dsgvo-gesetz.de/art-30-dsgvo/)) | Write down which data is processed for what. The exemption for small organisations does not apply to health data. |
| Report data breaches ([Art. 33](https://dsgvo-gesetz.de/art-33-dsgvo/) and [34 GDPR](https://dsgvo-gesetz.de/art-34-dsgvo/)) | Inform the families affected without delay. Whoever is the controller reports to the supervisory authority within 72 hours where possible and, if the risk is high, also to the people affected. |
| Protect children ([Art. 8 GDPR](https://dsgvo-gesetz.de/art-8-dsgvo/)) | In Germany the parents decide on consent for children under 16; in other countries the limit is between 13 and 16. |
| Name further recipients | Maps, weather, notification services, connected calendars and lists receive data depending on use. The [privacy information](datenschutz.en.md) lists them. A rented server belongs here too. |
| Delete | At the end, delete all data, keys and backups. Famio keeps backups for about five weeks; your own copies of the container or virtual machine come on top. |

## Rights of the families and their members

Every person has these rights individually, also towards the administrators of
their own family:

- **Information and taking data along:** every member downloads their own data
  under Settings → "Export my data". Administrators can export the whole
  family's data. If the family moves to its own server, the operator hands over
  the data folder and the key ([instructions, in German](../deploy/lxc/README.md))
  and deletes their copies afterwards.
- **Correction and deletion:** members change and delete entries in the app, and
  their own account too. Children's accounts are deleted by an administrator of
  the family. What cannot be done in the app the operator must take care of.
- **Restriction, objection and withdrawal:** consent can be withdrawn at any
  time, for example for the location.
- **Complaint:** every person can turn to a data protection supervisory
  authority ([Art. 77 GDPR](https://dsgvo-gesetz.de/art-77-dsgvo/)).

## Rights of the operator

- They decide whom to take in and may limit storage space, the number of members
  and areas.
- They may end the service, with a period agreed beforehand in which the family
  can take its data along.
- They may block a server temporarily if it is misused or endangers others.
- They may **not** look into the families' data without being asked, use it for
  their own purposes or pass it on, not even for troubleshooting. Help works by
  looking at the family's screen.

## Emergency button, location and health

The SOS alarm depends on the server and its internet connection. It does not
replace an emergency call to 112. If the server is down, the alarm does not reach
the family. Discuss this beforehand, otherwise the feature is better left unused.
Health notes in Famio are for guidance and do not replace medical advice.

## Before the first other family

- [ ] Roles clarified and, where needed, legal advice taken
- [ ] Impact assessment written, records set up
- [ ] Agreement made: purpose, protection, availability, costs, notice period,
  deletion
- [ ] Family informed that the operator can technically read along
- [ ] Own server, own key, own network, HTTPS only
- [ ] Backup restored and procedure for data breaches settled
- [ ] Deputy named in case the operator is unavailable

## Licence and liability

Famio is under the [PolyForm Strict License 1.0.0](../LICENSE). It allows
noncommercial use, but no changing or passing on. Whoever wants to take money
for running it needs written permission first. The software comes without
warranty. The Famio project is not a party to agreements between operators and
families, has no access to their servers and is not liable for their operation,
as far as the law allows.
