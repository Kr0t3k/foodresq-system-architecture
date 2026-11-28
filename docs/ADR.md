# Architectural Decision Records (ADRs) — FoodResQ B2B

This document summarizes the seven core architectural decisions made during the initial design of the **FoodResQ B2B** food surplus marketplace.

---

## ADR-001: Dual-Flow Marketplace Using a Single `listing` Table
- **Status:** Accepted
- **Decision:** Store both free donations (`donatie`) and discounted sales (`vanzare`) in a single `listing` table differentiated by `tip_anunt`. Columns `pret_unitar` and `moneda` are nullable and enforced via a SQL `CHECK` constraint (mandatory and `> 0` for sales; `NULL` for donations).
- **Rationale:** Splitting into two separate tables would duplicate geospatial, donor, quantity, expiration, and category columns. A unified schema keeps geo-matching queries, forms, and inventory logic simple while keeping user feeds cleanly separated by role.

## ADR-002: Transaction Tracking Only — No Payment Gateway in MVP
- **Status:** Accepted
- **Decision:** For discounted sales, the platform tracks reservations, total price (`cantitate * pret_unitar`), and pickup completion (`metoda_plata = 'cash_on_delivery'`), while physical payment happens directly between buyer and seller at pickup.
- **Rationale:** Integrating Stripe or Netopia (webhooks, refunds, reconciliation, PCI considerations) would consume 1–2 weeks of a 5-week MVP timeline. Online payments can be added cleanly post-MVP without breaking the transaction model.

## ADR-003: Logical Microservices (Modular Monolith Deployment)
- **Status:** Accepted
- **Decision:** Organize the NestJS backend into four clearly bounded modules — **Auth**, **Users (`Utilizatori`)**, **Listings (`Anunțuri`)**, and **Notifications (`Notificări`)** — deployed as a single containerized service for the MVP.
- **Rationale:** A 2-developer backend team on a 5-week schedule would lose velocity managing distributed deployments, network serialization, and cross-service debugging. Clean module boundaries allow future extraction into independent services if scaling requires it.

## ADR-004: PostgreSQL + PostGIS as Unified Relational and Geospatial Store
- **Status:** Accepted
- **Decision:** Use PostgreSQL 16 with the PostGIS 3.4 extension for all persistent business data and location-based proximity queries (`ST_DWithin` backed by GiST indexes).
- **Rationale:** Keeps the data tier simple (one transactional ACID database instead of syncing a separate geospatial store) while delivering sub-100 ms proximity queries at 100K+ records using standard SQL.

## ADR-005: Observer and Strategy Patterns for Matching & Notifications
- **Status:** Accepted
- **Decision:**
  - **Observer:** Redis Pub/Sub event bus decoupling `Listings` (`DonationCreated`, `ListingPublished`, `TransactionReserved`), `Users` (`NotifyVolunteers`, `NotifyClients`), and `Notifications` (stateless FCM dispatcher).
  - **Strategy:** Pluggable matching rules inside `Users` (`ByDistance`, `BySkill`, `ByAvailability` for volunteers; `ByDistance` for customers).
- **Rationale:** Placing matching logic inside the `Users` module (which owns user profiles and GPS coordinates) avoids extra synchronous cross-service calls and keeps the `Notifications` service focused solely on delivery.

## ADR-006: No Database Triggers — Explicit Backend Transactions
- **Status:** Accepted
- **Decision:** Enforce inventory invariants (such as updating `cantitate_disponibila` and listing `status`) inside explicit backend transactions using row-level locking (`BEGIN ... SELECT ... FOR UPDATE ... COMMIT`) rather than SQL triggers.
- **Rationale:** ORMs (Prisma, TypeORM) do not naturally reflect hidden trigger side effects, making trigger-based business logic harder to test, debug, and maintain. Explicit transactions keep concurrency safety visible in application code.

## ADR-007: Fixed Product Categories via Foreign Key (No Free Text)
- **Status:** Accepted
- **Decision:** Maintain `product_category` as a fixed lookup table (with `shelf_life_default_zile` for auto-populating default expiration windows), managed via service scripts rather than runtime user input.
- **Rationale:** Free-text categories quickly fragment into inconsistent labels (e.g., *"cartofi"*, *"Cartofi"*, *"cartof"*), breaking filtering and analytics. A fixed reference table ensures clean dropdowns and consistent reporting.
