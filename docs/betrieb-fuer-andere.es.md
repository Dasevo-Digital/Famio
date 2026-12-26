# Gestionar Famio para otras familias: derechos y obligaciones

Versión: 26 de diciembre de 2026 · [Deutsch](betrieb-fuer-andere.md) · [English](betrieb-fuer-andere.en.md)

Esta es una traducción de la versión alemana. Si ambas difieren, prevalece
la versión alemana.

Famio está pensado para la propia familia en el propio servidor. Quien gestiona
un servidor para otras familias, aunque sea gratis y solo para amigos, asume la
responsabilidad de sus datos: salud, niños, ubicaciones, mensajes, finanzas.
Esta página resume lo que eso significa.

Es una orientación y **no asesoramiento jurídico**. Se basa en el Reglamento
General de Protección de Datos (RGPD). Lo que solo se aplica en Alemania está
señalado. Suiza y los países de fuera de la UE tienen sus propias leyes. En caso
de duda, busca asesoramiento profesional antes de la primera familia ajena.

## Lo más importante

- **Un servidor por familia.** Famio conoce exactamente una familia por
  servidor. Dos familias en el mismo servidor verían los datos de la otra.
- **Quien gestiona el servidor puede leerlo todo.** El cifrado protege los
  discos y las copias de seguridad frente a ladrones, no frente a la persona que
  gestiona el servidor.
- **Las obligaciones del RGPD suelen aplicarse también a particulares** que
  ponen un servidor a disposición de otros.
- **Solo sin fines comerciales.** La [licencia](../LICENSE) no permite más.

## A quién se aplica

Quien usa Famio solo para su propia familia suele estar dentro de la excepción
doméstica: el reglamento no se aplica a actividades exclusivamente personales o
domésticas ([art. 2 RGPD](https://dsgvo-gesetz.de/art-2-dsgvo/)). Según el
[considerando 18](https://dsgvo-gesetz.de/erwaegungsgruende/nr-18/), no cubre a
quien proporciona a otros los medios para ello.

No está claro si un círculo cercano de amigos entra en ella. Cuenta por tanto
con las obligaciones de esta página, aunque no haya dinero ni oferta pública.
Famio no está pensado para una oferta pública.

## Qué puede hacer técnicamente quien gestiona el servidor

Las familias deben saberlo antes de introducir datos:

- Puede leer la base de datos, los archivos y las copias de seguridad, porque
  tiene la clave.
- En el registro del sistema ve el registro de auditoría con nombres, por
  ejemplo dispositivos nuevos, permisos cambiados o alarmas SOS.
- Puede modificar el servidor, apagarlo o perderlo.

A una familia que no quiera esto le conviene gestionar su propio servidor o usar
la app en un solo dispositivo con «Empezar sin servidor».

## Requisitos técnicos mínimos

El [art. 32 RGPD](https://dsgvo-gesetz.de/art-32-dsgvo/) exige una protección
adecuada al riesgo. Con datos de salud y de niños incluye como mínimo:

- **Separación:** un servidor propio por familia, en su propio contenedor o
  máquina virtual, con base de datos, clave, dirección y copias propias.
- **Red propia:** los administradores de una familia pueden indicar conexiones a
  otros servicios, también a direcciones de la red del servidor. Un servidor
  para otros debe estar en una red sin acceso a la red de casa.
- **Conexiones cifradas:** ofrecer solo HTTPS, dejar activado
  `FAMIO_REQUIRE_TLS` e indicar en `FAMIO_TRUSTED_PROXIES` exactamente el proxy
  propio.
- **Guardar la clave aparte:** no poner `FAMIO_KEY_FILE` en la carpeta de datos
  ni en la misma copia de seguridad que los datos.
- **Mantener al día:** instalar pronto las actualizaciones de Famio, del sistema
  operativo y del proxy.
- **Copias de seguridad:** comprobarlas con regularidad y practicar la
  restauración.
- **Sin cuenta propia:** quien gestiona el servidor entrega el código de
  configuración y la familia crea ella misma su administrador. Exigir la
  verificación en dos pasos a todos los adultos.
- **Solo lo necesario:** ocultar las áreas que no se necesiten en Administración
  del servidor → Áreas, sobre todo la ubicación. Conservar poco tiempo los
  registros.

## Obligaciones

| Obligación | Qué hay que hacer |
|---|---|
| Aclarar las funciones | Fijar de qué es responsable quien gestiona el servidor (por ejemplo, datos de contacto y registros) y dónde actúa por encargo de la familia. De ello dependen las demás obligaciones. |
| Base jurídica (art. 6 y [9 RGPD](https://dsgvo-gesetz.de/art-9-dsgvo/)) | Los datos de salud necesitan una base especial, normalmente el consentimiento explícito. También hay que aclarar qué ocurre con personas sin cuenta propia, como abuelos o canguros. |
| Informar ([art. 13 RGPD](https://dsgvo-gesetz.de/art-13-dsgvo/)) | Decir antes del uso: quién gestiona el servidor, cómo contactar, qué datos se guardan, para qué y cuánto tiempo, quién los recibe y qué derechos hay. Puede servir de base la [información sobre privacidad](datenschutz.es.md), añadiendo el contacto propio. |
| Contrato con cada familia ([art. 28 RGPD](https://dsgvo-gesetz.de/art-28-dsgvo/)) | Si se actúa por encargo, hace falta un contrato por escrito, también en formato electrónico: finalidad, tipos de datos, medidas de protección, otros proveedores, eliminación al final. |
| Evaluación de impacto ([art. 35 RGPD](https://dsgvo-gesetz.de/art-35-dsgvo/)) | Valorar por escrito los riesgos y las medidas antes de empezar. La [lista de las autoridades alemanas](https://www.datenschutzkonferenz-online.de/media/ah/20181017_ah_DSK_DSFA_Muss-Liste_Version_1.1_Deutsch.pdf) la menciona en el n.º 16 para datos de salud de apps móviles reunidos en un lugar central, aunque el tratamiento no sea a gran escala. |
| Delegado de protección de datos (solo Alemania) | Según el [§ 38 BDSG](https://www.gesetze-im-internet.de/bdsg_2018/__38.html), necesario sin importar el número de personas en cuanto la evaluación de impacto sea obligatoria. Hay un cambio previsto, pero aún no aprobado (diciembre de 2026). |
| Llevar un registro ([art. 30 RGPD](https://dsgvo-gesetz.de/art-30-dsgvo/)) | Anotar qué datos se tratan y para qué. La excepción para organizaciones pequeñas no vale con datos de salud. |
| Notificar brechas ([art. 33](https://dsgvo-gesetz.de/art-33-dsgvo/) y [34 RGPD](https://dsgvo-gesetz.de/art-34-dsgvo/)) | Informar sin demora a las familias afectadas. Quien sea responsable lo notifica a la autoridad de control, a ser posible en 72 horas, y si el riesgo es alto también a las personas afectadas. |
| Proteger a los niños ([art. 8 RGPD](https://dsgvo-gesetz.de/art-8-dsgvo/)) | En Alemania, los padres deciden sobre el consentimiento de los menores de 16 años; en otros países el límite está entre 13 y 16. |
| Nombrar a otros destinatarios | Mapas, tiempo, servicios de avisos, calendarios y listas conectados reciben datos según el uso. Figuran en la [información sobre privacidad](datenschutz.es.md). Un servidor alquilado también cuenta. |
| Eliminar | Al final, eliminar todos los datos, claves y copias. Famio conserva las copias unas cinco semanas; se suman las copias propias del contenedor o de la máquina virtual. |

## Derechos de las familias y de sus miembros

Cada persona tiene estos derechos individualmente, también frente a los
administradores de su propia familia:

- **Información y portabilidad:** cada miembro descarga sus datos en Ajustes →
  «Exportar mis datos». Los administradores pueden exportar los datos de toda la
  familia. Si la familia pasa a un servidor propio, quien gestiona el actual
  entrega la carpeta de datos y la clave
  ([instrucciones, en alemán](../deploy/lxc/README.md)) y después elimina sus
  copias.
- **Rectificación y eliminación:** los miembros cambian y eliminan entradas en la
  app, y también su propia cuenta. Las cuentas de niños las elimina un
  administrador de la familia. De lo que no se pueda hacer en la app se encarga
  quien gestiona el servidor.
- **Limitación, oposición y retirada:** el consentimiento se puede retirar en
  cualquier momento, por ejemplo para la ubicación.
- **Reclamación:** cada persona puede dirigirse a una autoridad de protección de
  datos ([art. 77 RGPD](https://dsgvo-gesetz.de/art-77-dsgvo/)).

## Derechos de quien gestiona el servidor

- Decide a quién acoge y puede limitar el espacio, el número de miembros y las
  áreas.
- Puede poner fin al servicio, con un plazo acordado de antemano en el que la
  familia pueda llevarse sus datos.
- Puede bloquear temporalmente un servidor si se usa de forma abusiva o pone en
  peligro a otros.
- **No** puede mirar los datos de las familias sin que se lo pidan, usarlos para
  fines propios ni transmitirlos, tampoco para buscar errores. Para ayudar basta
  con mirar la pantalla de la familia.

## Botón de emergencia, ubicación y salud

La alarma SOS depende del servidor y de su conexión a internet. No sustituye una
llamada de emergencia al 112. Si el servidor falla, la alarma no llega a la
familia. Conviene hablarlo antes; si no, es mejor no usar esta función. Las
indicaciones de salud de Famio son orientativas y no sustituyen el consejo médico.

## Antes de la primera familia ajena

- [ ] Funciones aclaradas y, si hace falta, asesoramiento jurídico
- [ ] Evaluación de impacto escrita y registro creado
- [ ] Acuerdo cerrado: finalidad, protección, disponibilidad, costes, plazo de
  fin, eliminación
- [ ] Familia informada de que quien gestiona el servidor puede leer los datos
- [ ] Servidor propio, clave propia, red propia, solo HTTPS
- [ ] Copia restaurada y procedimiento para brechas fijado
- [ ] Suplente nombrado por si falta quien gestiona el servidor

## Licencia y responsabilidad

Famio está bajo la [PolyForm Strict License 1.0.0](../LICENSE). Permite el uso no
comercial, pero no modificarlo ni redistribuirlo. Quien quiera cobrar por
gestionarlo necesita antes un permiso por escrito. El software se ofrece sin
garantía. El proyecto Famio no participa en los acuerdos entre quienes gestionan
servidores y las familias, no tiene acceso a sus servidores y no responde de su
funcionamiento, en la medida en que lo permita la ley.
