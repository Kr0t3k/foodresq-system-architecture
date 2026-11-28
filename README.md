# FoodResQ B2B — System Architecture (HLD & LLD)

> **Dual-flow food surplus marketplace architecture** connecting retailers and individual donors with volunteers/NGOs (free donations) and consumers (discounted sales), designed as a complete High-Level Design (HLD) and Low-Level Design (LLD) starter package for an 8-person multidisciplinary development team.

---

## Project Context

FoodResQ B2B is a web-based (PWA) food surplus platform concept inspired by the *"Too Good To Go"* model and adapted for the Romanian market with a dual social-and-commercial model:

- **Donations flow (`donatie`):** Retailers and individuals publish near-expiry surplus food for free; validated volunteers and NGOs receive proximity alerts and coordinate pickup for social distribution.
- **Discounted sales flow (`vanzare`):** Retailers offer surplus batches at reduced prices to end customers, with reservation tracking in-platform and cash-on-delivery settlement in the MVP.

Designed during the **Meta-Pro Internship Program (Apr–May 2026)** in an IT Architect role, serving as the technical blueprint that aligned Backend, Frontend, DevOps, QA, PM, and Business Analysis teammates from week 1.

> **Language note:** Diagram labels, database identifiers, API field names, and the full starter specification document (`docs/FoodResq_Architecture_RO.docx`) are in Romanian to match the target market and project team language. This `README.md` and `docs/ADR.md` provide a complete English overview.

---

## Repository Structure

```text
.
├── README.md                          # Architecture overview (English)
├── api/
│   └── openapi.yaml                   # OpenAPI 3.0.3 REST contract (auth, categories, users, listings, transactions)
├── db/
│   └── 001_initial_schema.sql         # PostgreSQL 16 + PostGIS schema, constraints, indexes & sample seed data
├── diagrams/
│   ├── 01_L1_context.png              # HLD L1 — System Context Diagram
│   ├── 02_L2_architecture.png         # HLD L2 — 6-Tier Container Architecture
│   ├── 03_erd.png                     # LLD — Entity-Relationship Diagram (ERD)
│   ├── 04_sequence_auth.png           # LLD — Authentication Flow (bcrypt + JWT)
│   ├── 05_sequence_listing_publish.png# LLD — Listing Publication + Async Matching (Strategy + Observer)
│   ├── 06_sequence_purchase.png       # LLD — Discounted Sale Reservation (Atomic Transaction)
│   └── 07_sequence_donation_accept.png# LLD — Volunteer Donation Pickup Flow
└── docs/
    ├── ADR.md                         # Architectural Decision Records (ADR-001 to ADR-007)
    └── FoodResq_Architecture_RO.docx  # Full HLD + LLD specification & team onboarding guide (Romanian)
```

---

## High-Level Design (HLD)

### 1. System Context (L1)

Five actors interact with the platform: **Corporate Donor/Seller**, **Individual Donor/Seller**, **Customer/Buyer**, **Volunteer/NGO** (mobile GPS location), and **Administrator** (DB/service scripts in MVP, no dedicated UI). External integrations are kept minimal and cost-free for the MVP: **Firebase Web Push (FCM)** for real-time browser alerts and **OpenStreetMap** for maps and geocoding.

![System Context L1](diagrams/01_L1_context.png)

### 2. Container Architecture (L2)

The system is structured across **six tiers**:
1. **Presentation:** Responsive React + PWA web application (Service Worker, IndexedDB, Background Sync for offline resilience).
2. **Reverse Proxy:** nginx / Traefik handling TLS 1.3 termination, load balancing, and static asset delivery.
3. **API Gateway:** Centralized JWT validation, URL prefix routing, rate limiting, and logging.
4. **Services (4 bounded modules, modular monolith MVP):**
   - **Auth:** Registration, `bcrypt` (cost 12) password hashing, short-lived access JWT (15 min) + refresh JWT (7 days).
   - **Users (`Utilizatori`):** Profile management, volunteer GPS updates, and geo-proximity matching (**Strategy pattern**: `ByDistance` / `BySkill` / `ByAvailability`).
   - **Listings (`Anunțuri`):** Dual-flow listing CRUD, atomic reservation transactions, and hourly batch expiration jobs.
   - **Notifications (`Notificări`):** Stateless dispatcher (**Observer pattern**) consuming Redis Pub/Sub events and pushing alerts via FCM.
5. **Data:** **PostgreSQL 16 + PostGIS** (source of truth + geospatial `ST_DWithin` queries) and **Redis 7 + BullMQ** (cache, Pub/Sub event bus, background queues).
6. **External:** Firebase Web Push (backend push notifications; OpenStreetMap is loaded client-side via Leaflet).

![Container Architecture L2](diagrams/02_L2_architecture.png)

---

## Low-Level Design (LLD)

### 3. Database Schema (ERD)

The relational model uses **4 core tables** defined in [`db/001_initial_schema.sql`](db/001_initial_schema.sql):
- `product_category` — Fixed lookup table with default shelf-life values (`shelf_life_default_zile`) to keep reporting clean and prevent free-text duplicates.
- `app_user` — Unified user table differentiated by `rol` (`vanzator_donator`, `client`, `voluntar`, `administrator`), supporting fixed addresses and mobile GPS coordinates (`GEOGRAPHY(POINT, 4326)` with a GiST spatial index).
- `listing` — Single table serving both donations and discounted sales via `tip_anunt`, enforced atomically by SQL `CHECK` constraints (prices required and `> 0` for sales; `NULL` for donations).
- `transaction` — Tracks reservations (`rezervat` -> `finalizat` or `anulat`), payment mode (`gratuit` vs `cash_on_delivery`), and total amount.

Key database conventions:
- **UUID v4** primary keys across all tables (safe for offline/PWA synchronization).
- **No database triggers:** All inventory invariants (`cantitate_disponibila`) are enforced in explicit backend transactions using `SELECT ... FOR UPDATE` to prevent race conditions and keep business logic visible to the ORM and testable.

![Entity-Relationship Diagram](diagrams/03_erd.png)

### 4. Critical Sequence Flows

| Flow | Highlights | Diagram |
| :--- | :--- | :--- |
| **Authentication** | `bcrypt.compare`, access JWT (15m) in memory + refresh JWT (7d) in `httpOnly` cookie | [04_sequence_auth.png](diagrams/04_sequence_auth.png) |
| **Publish Listing** | Fast synchronous `HTTP 201` followed by async Redis Pub/Sub matching (`Strategy` + `Observer`) and FCM push | [05_sequence_listing_publish.png](diagrams/05_sequence_listing_publish.png) |
| **Purchase Reservation** | Explicit `BEGIN ... SELECT FOR UPDATE ... COMMIT` atomic transaction preventing overbooking | [06_sequence_purchase.png](diagrams/06_sequence_purchase.png) |
| **Volunteer Donation Pickup** | Atomic pickup reservation with `metoda_plata = 'gratuit'` and donor push notification | [07_sequence_donation_accept.png](diagrams/07_sequence_donation_accept.png) |

<details>
<summary><strong>Expand to view all 4 sequence diagrams inline</strong></summary>

#### Authentication
![Authentication Sequence](diagrams/04_sequence_auth.png)

#### Listing Publication & Async Notification Matching
![Listing Publication Sequence](diagrams/05_sequence_listing_publish.png)

#### Discounted Sale Purchase (Atomic Transaction)
![Purchase Sequence](diagrams/06_sequence_purchase.png)

#### Volunteer Donation Acceptance
![Donation Acceptance Sequence](diagrams/07_sequence_donation_accept.png)

</details>

---

## REST API Contract

The OpenAPI 3.0.3 specification ([`api/openapi.yaml`](api/openapi.yaml)) defines the contract used by both Frontend (TypeScript client generation) and Backend:

| Group | Endpoints | Purpose |
| :--- | :--- | :--- |
| **Auth** | `POST /auth/register`, `POST /auth/login`, `POST /auth/refresh`, `GET /auth/me` | Account onboarding, JWT issuance, current user profile |
| **Categories** | `GET /categories` | Read-only fixed product categories & default shelf-life |
| **Users** | `GET /users/nearby`, `PUT /users/{id}/location` | Proximity matching & live GPS updates for mobile volunteers |
| **Listings** | `GET /listings`, `POST /listings`, `GET /listings/{id}`, `PUT /listings/{id}` | Filtered dual-flow feed & donor listing management |
| **Transactions** | `POST /transactions`, `PATCH /transactions/{id}` | Atomic reservation creation & status transition (`finalizat` / `anulat`) |

---

## Technology Stack & Non-Functional Requirements

| Layer | Technology | Rationale |
| :--- | :--- | :--- |
| **Frontend / PWA** | React 18, TypeScript, Vite, Tailwind, Workbox, Leaflet + OpenStreetMap | Single responsive codebase, offline-first caching, zero map API cost |
| **Reverse Proxy** | nginx or Traefik | TLS 1.3 termination, load balancing, static asset compression |
| **Backend** | NestJS 10 (Node.js 20 LTS) + Prisma / TypeORM | Native modular architecture (4 bounded modules), shared TypeScript types |
| **Database** | PostgreSQL 16 + PostGIS 3.4 | ACID transactions + fast geospatial proximity queries (`ST_DWithin` + GiST) |
| **Cache & Events** | Redis 7 + BullMQ | Event bus (Pub/Sub), caching, scheduled batch expiration jobs |
| **Security** | JWT RS256, bcrypt (cost 12), TLS 1.3, rate limiting | Industry-standard authentication and data protection aligned with GDPR |
| **Notifications** | Firebase Cloud Messaging (Web Push) | W3C Web Push standard, free tier suitable for MVP volumes |
| **DevOps / CI** | Docker (multistage), docker-compose, GitHub Actions, AWS ECS Fargate (prod target) | Reproducible local dev environment and clear cloud scaling path |

**Target NFRs:** 99.99% availability (Multi-AZ target), scalability from 1K to 100K users, alert latency `< 5s` end-to-end (`HTTP 201` in `< 200ms` + async push), offline-first PWA capability, and OWASP ASVS L2 security baseline.

---

## Key Architectural Decisions (ADRs)

Full rationale is documented in [`docs/ADR.md`](docs/ADR.md):

- **ADR-001:** Unified `listing` table for both donations and discounted sales (enforced by SQL `CHECK` constraints).
- **ADR-002:** Cash-on-delivery settlement in MVP — no external payment gateway overhead during a 5-week build.
- **ADR-003:** Logical microservices (4 bounded modules) deployed as a single NestJS container to match team size.
- **ADR-004:** PostgreSQL + PostGIS as unified relational and geospatial data store.
- **ADR-005:** Explicit Observer (Redis Pub/Sub) and Strategy (matching rules) design patterns.
- **ADR-006:** No database triggers — explicit `SELECT ... FOR UPDATE` backend transactions for inventory consistency.
- **ADR-007:** Fixed product categories (`FK` lookup table) instead of free-text categories.

---

## Author

**Andrei Dragusanu** — Statistics Student at ASE Bucharest (CSIE)  
[LinkedIn](https://www.linkedin.com/in/a-dragusanu/)
