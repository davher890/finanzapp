# FinanzApp

Gastos e ingresos de casa, por categorías y por meses: la hoja de Excel "Gastos" convertida en app.

```
finanzapp/
├── api/   API REST (Node + Express + TypeScript). Es lo único que habla con Supabase.
└── app/   Front en Flutter (web, macOS, iOS, Android). Solo habla con la API.
```

## Cómo se traduce el Excel

| Excel | FinanzApp |
|---|---|
| Pestaña **Total gastos** (Fecha, Movimiento, Mas datos, Importe, Saldo) | tabla `finanzapp.transactions` |
| Pestaña **Metadata** (cabecera = categoría, debajo los conceptos) | tablas `finanzapp.categories` y `finanzapp.concepts` |
| Columna **Categoria** (`COUNTIF` sobre Metadata) | se calcula en la API: la primera categoría (por orden) con un concepto que coincide. Sin distinguir mayúsculas, con comodines `*` y `?`, espacios repetidos colapsados |
| Pestaña **Agregado** | `GET /reports/summary/:mes` y pantalla **Meses** |

**Sugerencias de categoría.** Para cada movimiento sin categoría se proponen hasta 3 categorías:
- **Otros usuarios** ya tienen ese mismo movimiento asignado (se empareja por nombre de categoría; si tú no la tienes, se ofrece crearla). Lo hace la función `finanzapp.suggest_from_others` (`sql/003`): recibe solo tus movimientos y devuelve el nombre de la categoría y cuántos usuarios la usan, nunca conceptos, importes ni identidades de otros.
- **Parecido a tus conceptos** (trigramas de caracteres + TF-IDF, sin servicios externos). Con los datos reales acierta la 1ª sugerencia ~65 % de las veces y, cuando la puntuación es ≥ 50 % ("segura"), ~93 %. Las de menos del 25 % no se muestran.
- Si varios movimientos solo se diferencian en un código tras `*` (`AMAZON* 5S5K607T5`), se propone un concepto con comodín (`AMAZON*`).

**Ficheros admitidos.** `.xlsx` y `.xls` (el extracto que descarga el banco, incluidos los `.xls` que en realidad son HTML). Se busca la fila con las cabeceras `Fecha`, `Movimiento`, `Más datos`, `Importe` y `Saldo` en las 15 primeras filas, así que puede haber títulos encima y columnas de más (como `Fecha valor`). Los textos en formato español (`-41,76`, `23/11/2026`) se interpretan correctamente.

**Cuentas y tarjetas.** Cada cargo pertenece a una cuenta o tarjeta del usuario (solo nombre y tipo, sin números). La app envía la seleccionada en la cabecera `X-Account-Id` y la API filtra por ella los cargos, meses, resúmenes, búsquedas e importaciones. Las categorías y conceptos son comunes a todas. Borrar una cuenta borra sus cargos. Los importes se guardan como vienen del banco; en una **tarjeta** el extracto trae los cargos en positivo, así que la API les cambia el signo al leer y al escribir: en la API y en la app un gasto siempre es negativo.

**Cargos únicos.** Los cargos de cuentas están en `transactions` y los de tarjetas en `card_transactions`, cada tabla con su clave única (un saldo o "más datos" vacío cuenta como igual a otro vacío):
- **Cuenta:** `(usuario, cuenta, fecha, importe, saldo)`. El movimiento y "más datos" no cuentan: el mismo cargo puede traer textos distintos según el fichero.
- **Tarjeta:** `(usuario, tarjeta, fecha, movimiento, más datos, importe, saldo)`. Los extractos de tarjeta no traen saldo, así que dos compras del mismo día y mismo importe en comercios distintos son cargos distintos.

La API elige la tabla según el tipo de la cuenta seleccionada y, para leer, junta las dos. Por eso no se puede cambiar el tipo de una cuenta o tarjeta que ya tiene cargos. Al añadir un cargo a mano que ya existe, la API responde 409. Al subir un Excel se omiten los cargos que ya existen y las filas repetidas dentro del propio fichero, así que subir el mismo fichero dos veces no duplica nada.

Tipos de categoría (sustituyen a los `">0"`/`"<0"` de las fórmulas de Agregado):

- **gasto**: todo cuenta como gasto (una devolución reduce el gasto).
- **ingreso**: todo cuenta como ingreso (NOMINA).
- **mixto**: lo negativo es gasto y lo positivo ingreso (BIZUM, TRANSFERENCIA).
- Lo que no encaja en ninguna categoría va a **OTROS** (gastos).

Al importar la pestaña Metadata, NOMINA se crea como *ingreso*, BIZUM y TRANSFERENCIA como *mixto* y el resto como *gasto* (se puede cambiar después).

## 1. Supabase

1. En el **SQL Editor** del proyecto ejecuta [`api/sql/001_finanzapp.sql`](api/sql/001_finanzapp.sql). Crea el esquema `finanzapp`, las tablas, la vista `months` y las políticas RLS (cada usuario solo ve sus datos).
   Si la base de datos se creó con una versión anterior de ese fichero, ejecuta también [`api/sql/002_transactions_unique.sql`](api/sql/002_transactions_unique.sql): borra cargos repetidos y añade la restricción de unicidad.
   Para que las sugerencias de categoría tengan en cuenta lo que han asignado otros usuarios, ejecuta [`api/sql/003_suggest_from_others.sql`](api/sql/003_suggest_from_others.sql) (sin ella, las sugerencias funcionan solo con tus datos).
   Ejecuta [`api/sql/004_transaction_category_override.sql`](api/sql/004_transaction_category_override.sql) para poder cambiar la categoría de un cargo concreto desde la búsqueda (añade `transactions.category_override_id`). **Es obligatoria**: la API lee esa columna.
   Ejecuta [`api/sql/005_accounts.sql`](api/sql/005_accounts.sql) para tener cuentas y tarjetas (tabla `accounts` y `transactions.account_id`). Los cargos que ya tenías pasan a una cuenta "Cuenta principal". **Es obligatoria**: la API filtra los cargos por cuenta.
   Ejecuta [`api/sql/006_card_amount_sign.sql`](api/sql/006_card_amount_sign.sql) para que el neto de cada mes de una tarjeta tenga el signo correcto (no modifica ningún cargo).
   Ejecuta [`api/sql/007_card_transactions.sql`](api/sql/007_card_transactions.sql): pasa los cargos de tarjeta a su propia tabla `card_transactions` (sin borrar ninguno) y cambia la clave única de los de cuentas a `(usuario, cuenta, fecha, importe, saldo)`. **Borra** los cargos de cuentas que solo se diferencian en el movimiento o en "más datos" (los fusiona en el más antiguo); el fichero incluye una consulta para ver antes cuáles serían. Antes de ejecutarla, comprueba que cada tarjeta tiene el tipo *Tarjeta*: los cargos de una tarjeta guardada como *Cuenta* se tratarían como de cuenta.
2. En **Project Settings → API → Exposed schemas** (Data API) añade `finanzapp`.
3. En **Authentication → Providers** deja activo *Email*. Si "Confirm email" está activado, tras registrarse hay que confirmar el correo antes de entrar.
4. En **Authentication → URL Configuration** (necesario para "¿Has olvidado tu contraseña?"):
   - **Site URL**: `https://finanzapp.<tu-subdominio>.workers.dev` (la URL del Worker, o tu dominio si le pones uno)
   - **Redirect URLs**: `https://finanzapp.<tu-subdominio>.workers.dev/**` y, para probar en local, `http://localhost:8787/**`

   El enlace del email de recuperación vuelve a la app web con los tokens en la URL (`#access_token=…&type=recovery`); la app los lee, los borra de la barra de direcciones y muestra la pantalla de nueva contraseña. Si la URL de vuelta no está en la lista, Supabase manda al Site URL.
   Con el servidor de correo por defecto de Supabase solo se envían unos pocos emails por hora; para uso real conviene configurar un SMTP propio en **Authentication → Emails**.

## 2. API (`api/`)

Requisitos: Node 22.18+.

```bash
cd api
cp .env.example .env   # rellena SUPABASE_URL y SUPABASE_ANON_KEY
npm install
npm run dev            # http://localhost:3000
```

La API usa la clave pública (anon/publishable) y reenvía el JWT del usuario a Supabase, así que todas las consultas pasan por RLS. No necesita la service role key.

Comprobaciones:

```bash
npm run typecheck
npm test                                              # tests de lógica
FINANZAPP_TEST_XLSX=/ruta/Gastos.xlsx npm test        # además reproduce la pestaña Agregado y la compara con Excel
```

### Endpoints

| Método | Ruta | Descripción |
|---|---|---|
| POST | `/auth/signup` | Registro `{email, password}` |
| POST | `/auth/login` | Login → `access_token`, `refresh_token` |
| POST | `/auth/refresh` | Renueva la sesión |
| POST | `/auth/forgot-password` | Envía el email de recuperación `{email, redirect_to?}` (responde igual exista o no la cuenta) |
| POST | `/auth/reset-password` | Nueva contraseña con los tokens del enlace `{access_token, refresh_token, password}` → sesión |
| POST | `/auth/change-password` | Cambia la contraseña desde el perfil `{current_password, new_password}` → sesión nueva |
| GET | `/auth/me` | Usuario actual (email, fecha de alta, último acceso) |
| GET | `/accounts` | Cuentas y tarjetas con su nº de cargos |
| POST | `/accounts` | Crear `{name, kind}` (`kind`: `cuenta` o `tarjeta`) |
| PATCH / DELETE | `/accounts/:id` | Editar / borrar (borra también sus cargos) |
| GET | `/categories` | Categorías con conceptos y nº/total de cargos (de la cuenta, si llega `X-Account-Id`) |
| POST | `/categories` | Crear `{name, kind}` |
| PATCH / DELETE | `/categories/:id` | Editar / borrar |
| PUT | `/categories/order` | Reordenar `{ids: [...]}` |
| POST | `/categories/:id/concepts` | Añadir concepto `{pattern}` |
| DELETE | `/categories/concepts/:id` | Quitar concepto |
| GET | `/categories/uncategorized` | Movimientos sin categoría (OTROS), del más reciente al más antiguo, con hasta 3 categorías sugeridas |
| POST | `/categories/concepts/bulk` | Alta de varios conceptos `{items: [{category_id, pattern}]}` (los repetidos se ignoran) |
| POST | `/categories/import` | Importar la hoja `Metadata` de un .xlsx/.xls (multipart `file`) |
| GET | `/transactions?month=YYYY-MM` | Cargos con su categoría |
| POST | `/transactions` | Cargo manual `{date, movement, details?, amount, balance?}` |
| PATCH / DELETE | `/transactions/:id` | Editar / borrar |
| PUT | `/transactions/:id/category` | Categoría manual del cargo `{category_id}` (`null` vuelve a la automática) |
| POST | `/transactions/upload[?dry_run=1]` | Subir un .xlsx o .xls de cargos (multipart `file`); omite los que ya existen y los repetidos en el fichero |
| GET | `/reports/months` | Meses con datos agrupados por año |
| GET | `/reports/summary/:month` | Resumen tipo Agregado |
| GET | `/reports/search?q=REGEX[&details=1]` | Búsqueda por expresión regular + total por mes |
| GET | `/reports/duplicates[?days=N]` | Posibles duplicados: grupos de cargos con el mismo importe y signo (en cuentas, también el mismo saldo), a como mucho N días uno de otro (sin `days`, cualquier fecha) |

Todas salvo `/auth/*` requieren `Authorization: Bearer <access_token>`. Las de `/transactions` y `/reports` requieren además `X-Account-Id: <id de la cuenta o tarjeta>`.

## 3. Front (`app/`)

```bash
cd app
flutter pub get
flutter run -d chrome --dart-define=API_URL=http://localhost:3000
# o: flutter run -d macos --dart-define=API_URL=http://localhost:3000
```

En el emulador de Android usa `API_URL=http://10.0.2.2:3000`. Sin `API_URL`, la web llama a `/api` en su propio dominio (como en el Worker) y el móvil a `http://localhost:3000`.

Pantallas: login/registro (con "¿Has olvidado tu contraseña?"), nueva contraseña (al abrir el enlace del email), perfil (datos de la cuenta y cambio de contraseña), cuentas y tarjetas (con el selector arriba a la derecha), inicio (qué es FinanzApp), añadir cargos (manual o Excel), categorías (crear, conceptos, importar Metadata, asignar los "sin categoría"), meses (resumen tipo Agregado), búsqueda por expresión regular y posibles duplicados (mismo importe y signo).

### APK de Android e instalación en el móvil

Requisitos: Android SDK (`flutter doctor`) y el móvil con **Opciones de desarrollador → Depuración USB** activada, conectado por USB (acepta el aviso de "¿Permitir depuración USB?").

```bash
cd app

# 1. Generar el APK apuntando a la API publicada
flutter build apk --release --dart-define=API_URL=https://finanzapp.<tu-subdominio>.workers.dev/api

# 2. Comprobar que el móvil aparece
flutter devices

# 3. Instalarlo en el móvil conectado
flutter install --release
```

El APK queda en `app/build/app/outputs/flutter-apk/app-release.apk`. También se puede instalar con `adb install -r build/app/outputs/flutter-apk/app-release.apk`, o copiarlo al móvil y abrirlo (hay que permitir "instalar apps de fuentes desconocidas").

Notas:
- `API_URL` se fija al compilar: si cambia la URL de la API, vuelve a generar el APK.
- La API del Worker está bajo `/api`: no olvides ese sufijo en `API_URL`.
- El APK de release se firma con la clave de depuración (configuración por defecto de Flutter), válido para instalarlo en tus dispositivos pero no para publicarlo en Google Play.
- El identificador de la app en Android es `com.davher890.finanzapp` (en `android/app/build.gradle.kts`). Android trata como la misma app cualquier APK con ese identificador: al instalar se actualiza la anterior, no se toca ninguna otra app.
- Si una versión anterior de FinanzApp se firmó con otra clave y la instalación falla, desinstala solo FinanzApp: `adb uninstall com.davher890.finanzapp`.

## 4. Despliegue en Cloudflare Workers

Todo va en **un solo Worker** ([`api/wrangler.jsonc`](api/wrangler.jsonc)):

- `/api/*` → la API Express ([`api/src/worker.ts`](api/src/worker.ts)), que funciona en Workers gracias a `nodejs_compat`.
- Cualquier otra ruta → la web de Flutter (`app/build/web`) como ficheros estáticos, con `index.html` para las rutas de la app.

Al estar en el mismo dominio, la web no necesita `API_URL` ni CORS.

Primera vez (desde `api/`):

```bash
npx wrangler login
npx wrangler secret put SUPABASE_URL
npx wrangler secret put SUPABASE_ANON_KEY
npm run deploy          # compila la web de Flutter (scripts/build-web.sh) y despliega el Worker
```

Opcional, como variable del Worker en el panel de Cloudflare: `APP_URL` (adónde lleva el enlace de recuperación de contraseña pedido desde el móvil; sin ella, Supabase usa la Site URL).

Para desplegar en cada push, en **Workers & Pages → finanzapp → Settings → Builds** conecta el repositorio con:
- Root directory: `api`
- Build command: `npm run build:web` (si la imagen de build no tiene Flutter, el script descarga el estable)
- Deploy command: `npx wrangler deploy`

Probar el Worker en local (web + API en http://localhost:8787): crea `api/.dev.vars` con `SUPABASE_URL` y `SUPABASE_ANON_KEY`, compila la web (`npm run build:web`) y ejecuta `npm run worker:dev`.

La API limita los Excel subidos a 4 MB.
