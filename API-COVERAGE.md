# Oyudent warehouse API coverage

The new Flutter interface uses the Warehouse 1.7.3 API contracts. `lib/warehouse_api.dart` handles the admin endpoints. `lib/connected_warehouse.dart` maps server IDs to products, variants and shelf balances. `lib/connected_actions.dart` validates catalog and receipt submissions, and `lib/invoice_api.dart` reads receipt and transfer history. All screens use the same Flutter app and sign-in session.

This inventory describes client methods. Each screen decides which actions to expose, and Oyudent checks the signed-in account's permissions. The automated checks use mock HTTP responses, local HTTP listeners and temporary SQLite databases. They do not certify live credentials, account permissions or production writes.

## Connection and session

Warehouse reuses a single HTTP client during a signed-in session. A full refresh shares its verified directory with the invoice reads for that same account and branch selection. A separate invoice refresh requests the directory again. Overview reads the resulting snapshots locally. Its refresh button starts a full refresh.

`InvoiceBook.defaultBaseUrl` selects the direct admin root `https://api.oyudent.com/admin/api/v1` or the same-origin `/warehouse-api` proxy in a web build with `WAREHOUSE_SERVER=true`. Web server deployments must serve that proxy alongside Flutter. A static file server alone cannot handle those requests.

| Method and route | Client | Purpose |
| --- | --- | --- |
| POST `/admin-user/login` | `loginOyudent` in `lib/login_api.dart` | Send username and password |
| GET `/admin-user/info` | `loginOyudent`, `checkOyudentConnection` | Verify the session or probe connectivity |
| GET `/branch/ref`, `/branch/list` | `branches`, `branchList` | Load the branch directory for the account |
| GET `/company/ref` | `companies` | Read billing company references for comparison |
| POST `/company/check-info` | `companyNameByRegister` | Send only `regNo` to `https://admin.oyudent.com/api/company/check-info` and read `result.data.name` |

Create one `WarehouseApi` per session with the token returned by login. The client uses the bearer internally. A company registry lookup uses a separate unauthenticated service and never forwards that token. A 401 from the authenticated service raises `InvoiceSignInExpired`. A 403 indicates insufficient permission. After an unconfirmed write, refresh the record before trying again. The client does not automatically replay mutations.

Branch selection uses the exact `id`, `branch_id`, `branchId` or `branchID` from `/branch/ref`. Duplicate rows with one ID merge. Separate locations with the same name stay selectable by ID. Branch names alone must be unambiguous. Contradictory ownership is excluded. Product and stock downloads can succeed independently. If either fails, the client marks the view as incomplete. An unavailable balance is unknown.

## Catalog and reference data

| Method and route | Client | Fields and behavior |
| --- | --- | --- |
| GET `/product/list`, `/product/ref` | `products`, `productRefs` | Sorted product list with fallback to lightweight references |
| GET `/product/{id}` | `product` | Verify the returned ID and scope embedded variants |
| GET `/product/variant/list` | `variants` | Optional `product_id`. On selection, load missing variants for this product, then check its product detail if needed |
| POST `/product/` | `saveProduct` | Create or edit by `id`. Requires `name`, `categoryCode`, `supplierCode`. Also supports `mnName`, `code`, `description`, `countryCode` and catalog metadata |
| POST `/product/variant/` | `saveVariant` | `productId`, `id`, `barCode`, `weight`, `colorCode`, `sizeCode`, `unitCode`. New variants send an empty `warehouseStock` |
| POST `/product/variant/barcode/generate` | `generateBarcode` | `supplierCode` and `categoryCode`. Use the returned code when registering a variant |
| POST `/product/image`, `/product/variant/image` | `uploadImage` | Multipart `image`, `productId` and optional `productVariantId` |
| POST `/product/excel` | `importExcel` | Multipart `file`, optional `images_zip`, `branch_id`, `dry_run` and `upsert`. Defaults to preview |
| GET `/partner/list` | `partners` | Supplier codes accepted by the product form, paired with manufacturer reference labels |
| GET `/ref-data/{group}` | `refs` | Dropdown choices |
| GET `/ref-data/ref/list` | `referenceList` | Directory data filtered by `parent_code`, including manufacturer labels and fallback categories |
| POST `/ref-data/save/ref` | `saveReference` | `id`, `parentCode`, `name`, `additional` |
| DELETE `/ref-data/delete/{id}` | `deleteReference` | Remove a reference by its server ID |

The signed-in reference editor reads the selected group directly through `/ref-data/ref/list` with `parent_code`, `no_paginate=1` and the active `branch_id`. The supplier lookup for registration remains separate. The reference editor supports `COUNTRY`, `PRODUCT_PARENT_CATEGORY`, `PRODUCT_CATEGORY`, `PRODUCT_MANUFACTURER`, `PRODUCT_COLOR`, `PRODUCT_SIZE` and `PRODUCT_UNIT`. Product and variant edits strip embedded stock balances to prevent replaying inventory from a catalog read.

## Stock, invoices and counts

The Go stock response can include a promotional price alongside the original price. Warehouse prefers `base_unit_price` and `base_price` for the original selling price. If the branch supplies no minimum quantities, the alert limit is local to the current session and branch ID. A failed stock read shows an unavailable state. Fractional and malformed quantities are excluded from whole-unit totals with a warning.

For a count correction, the app checks the selected report and reads affected receipts without loading outgoing orders. It uses the branch report list as a fallback when the detail lacks ownership or status. Up to four independent receipt reads run together. Writes are sequential. The supplied Go count handler validates an existing stock allocation on each shelf and can reject a move to a previously unassigned shelf.

| Method and route | Client | Fields and behavior |
| --- | --- | --- |
| GET `/warehouse/ref/list` | `warehouses` | Warehouse references |
| POST `/warehouse/` | `saveWarehouse` | Create by name and address |
| PUT `/warehouse/:id/layout` | `saveLayout` | Versioned grid, walls, rack dimensions and shelf IDs |
| GET `/warehouse/locations` | `locationData`, `locations` | Warehouses, shelves, balances and recent branch-scoped history. Activity displays the shelf records alongside receipts and transfer orders without replaying changes to balances. |
| POST `/warehouse/locations` | `saveLocation` | `kind=save` creates or edits a shelf. `kind=move` moves stock between locations |
| DELETE `/warehouse/locations/:id` | `deleteLocation` | Removes an empty shelf address and its place on the shared map. 409 when it holds stock, is in a pending count or is not the last column |
| GET and POST `/warehouse/incoming`, POST `/warehouse/incoming/:id/close` | `incoming`, `saveIncoming`, `closeIncoming` | Versioned incoming invoices of the branch. 404 keeps them on this device |
| GET and POST `/warehouse/product-requests`, GET `/warehouse/product-requests/:id`, POST `/warehouse/product-requests/:id/resolve` | `productRequests`, `saveProductRequest`, `productRequest`, `resolveProductRequest` | Missing products with photos. The list omits photos |
| GET `/order/get-available-stocks` | `stocks` | Received balances by branch with only_received=1 and permission-scoped costs |
| GET `/order/list` | `orders` | Optional `status_code`, including `ORDER_STATUS_PENDING` and `ORDER_STATUS_DELIVERED` |
| GET `/order/item/list` | `salesLines` | Forecast reads branch order lines on demand and joins them to `/order/list` by order ID. It counts shipped and delivered customer sales in the selected period, excluding internal transfers. Incomplete sales history blocks an estimate. |
| GET `/order/detail/{id}` | `orderDetails` | Normalize `items`, `lines` or `products` to `items` |
| POST `/order/` | `updateReturnedTransfer` | Update an existing returned transfer with its original POS order ID and sending branch after confirmation |
| POST `/order/` | `createTransfer` | Creates a pending order for the other company. `requestId` makes a retry return the first order |
| POST `/order/{id}/ship` | `shipTransfer` | Same dispatch transaction as POS. The empty JSON object uses the server's current time. A successful response must identify the original order. The server enforces `POST_API_V1_ORDER_ID_SHIP` or super-admin access. |
| GET `/order/internal-transfer/list` | `internalTransfers` | Account-level POS comparisons between branches |
| GET `/in-invoice/list` | `receipts` | Receiving branch owns each invoice, including one linked to another branch's order |
| GET `/in-invoice/stock-detail/list` | `stockDetails` | Optional `in_invoice_id` for lines of a selected receipt |
| POST `/in-invoice/` | `saveReceipt` | Optional `id`, `branchId`, `invoice_number`, `in_invoice_date` and `list` |
| GET `/warehouse/counts` | `counts` | Count history or report detail by `id` |
| POST `/warehouse/counts` | `submitCount` | Array of `stock_id`, optional `placements` (per-shelf expected, counted and note) or legacy `location_id`, `expected`, `counted`, optional `expiration_date` and UTC `at` |
| GET `/warehouse/counts/review` | `reviewCounts` | Reports available to the reviewer or detail by `id` |
| POST `/warehouse/counts/decision` | `decideCount` | `id`, `action` set to `approved` or `rejected`, and `reason` |

Opening a received invoice runs a detail query with both `in_invoice_id` and `branch_id`. The editor requires complete original line identities and uses `first_quantity` for the received amount. The pre-save query checks for changes to the original details. Updates post the existing invoice `id` and each original `stock_id` without resubmitting shelf placements. Linked receiving records remain read-only. Edit the corresponding returned order from Transfers.

For a shipped or delivered transfer, the quantity check requires the receiving branch, the expected receipt UUID and the exact `TR-<order ID>` invoice number. It compares summed original quantities by variant, so later sales do not create discrepancies. Checking a transfer never dispatches it or changes stock.

The sending branch can dispatch a verified `PENDING` or `PROCESSING` transfer. Warehouse checks the server's company naming rules, reads the latest order for review and checks authorization, balances and order details again after confirmation.

Each selected stock row sends `stockId`, `inInvoiceId`, `batchNumber` and `expirationDate` (calendar day or empty). The item note retains a versioned, URL-safe copy of the selection for order details and returned orders. The server must validate these fields against the locked source row. The older FIFO handler can issue a different lot and does not preserve the batch on receiving stock. The Warehouse client requires `transfer_lots_supported: true` on order details before dispatching an order containing these selections. The API update must also be deployed before dispatching such an order through POS or Admin.

Each selected lot is checked against current stock by source ID, receipt, warehouse, product, variant, batch, date and available quantity. After dispatch, the comparison groups the actual receiving quantities by warehouse, variant, lot and expiry. The order note never supplies the receiving stock's batch or date.

After dispatch, Warehouse refreshes stock and invoices and verifies the linked receipt independently. A lost reply leaves a session marker and a read-only status check. Warehouse never sends a status-only change, creates a second receipt or automatically repeats the dispatch.

A receipt item groups `product_id`, `product_variant_id`, `unit_cost`, `net_unit_price`, `gross_unit_price` and `expiration_date`. Each item contains `lines` with `warehouse_id`, `quantity`, `batch_number` and optional `placements`, `stock_id` and `include_in_stock_report`. The client sets the branch on the header and each item. The original project uses POS reads for intercompany transfers. It did not expose an admin route for creating POS sales or deleting remote shelves.

## Warehouse server features

| Method and route | Client | Behavior |
| --- | --- | --- |
| GET and POST `/warehouse-api/box-requests` | `boxRequests` | Branch inbox, details, submission and role-controlled actions handled by `tools/box_inbox.py` |
| GET and POST `/warehouse-api/counts` | `archivedCounts`, `archiveCount` | Older per-user SQLite count archive with `product`, `detail`, `expected`, `counted`, `at`, `key`. Saving an archive does not change stock |

Server-only inbox and archive calls are disabled on direct admin connections. The server verifies the account and branch. Active count submission and approval always use the upstream `/warehouse/counts` routes.

Each finished count session sends one array in one `POST /warehouse/counts`, with one row per stock ID and nested shelf placements. Warehouse uses the returned report ID to read back every session, including single-stock counts. It compares stock IDs, expected and counted quantities, individual shelf allocations, expiry and notes carrying proposed changes. Reviewers recheck the saved report before approving the full session. Later receipt corrections are grouped by the original delivery invoice.

For a new receipt, Warehouse reads the scalar invoice ID returned by Go or the named ID returned by older servers. It combines split-shelf costs before calculating the lot's unit cost and keeps an explicitly entered VAT-inclusive price. An accepted receipt remains marked unconfirmed in the current session until the invoice date, lines, prices, received quantities and shelf balances match. If the server supplies no ID, confirmation requires a unique number and supplier match in the branch. Refresh to recheck the saved data without posting a second receipt.

## Connected screens

The signed-in Overview, Inventory, All products, Receipts, Transfers, Warehouses, Stock count and Reference data screens use the selected branch. Incoming invoices are shared through the server and fall back to this device on older servers. Layouts are versioned on the server. Older servers without layout_version retain local storage. New warehouse records and shelf addresses use the API. The sender can dispatch the pending order in Warehouse, POS or Admin. Only the sending branch can edit a returned order. The app reloads its details to check for conflicts before saving. A missing server endpoint cannot be replaced by a local balance change. The approval importer is read-only and does not start another app.

## Verification

Run `flutter test --no-pub test/receipt_roundtrip_test.dart test/count_roundtrip_test.dart` to exercise receipt posting and count approval over loopback HTTP. Both tests bind to an ephemeral port on 127.0.0.1 and use synthetic data. They verify the returned quantities, lot numbers, expiration dates, prices and shelf assignments from fresh reads.

For the optional web relay, run `python tools/test_warehouse_server.py` and `flutter test --platform chrome --dart-define=WAREHOUSE_SERVER=true test/warehouse_server_mode_test.dart`. The Python tests use temporary storage for archives and photo requests with simulated upstream authentication.

Run `flutter test --no-pub test/warehouse_api_test.dart` and `dart analyze lib/warehouse_api.dart lib/warehouse_api_paging.dart test/warehouse_api_test.dart`. Tests cover route and payload contracts, multipart forms, Unicode, branch isolation, linked receipt ownership, page retries, malformed responses, expired sessions, server-only guards and uncertain writes. The client never follows pagination URLs supplied in a response. It requests additional pages from the original route and rejects incomplete results if a clean restart fails.


## Directory and count behavior

An approved count can update a verified POS opening through `POST /in-invoice/`. It must match the original branch, invoice, product, variant, warehouse and stock IDs. The original stock detail must have exactly one row with `first_quantity = 0`. Warehouse sends the same opening ID, number and stock ID with quantity zero, omits the invoice date and keeps shelf movement separate. The count decision owns the balance change. The app checks the balance before approval and reads it back with the lot, expiry and prices after the update. POS openings remain read-only in the standard receipt editor.

The manufacturer directory keeps editable PRODUCT_MANUFACTURER rows. It adds distinct supplier and catalog names from the current branch snapshot, each labelled with its source and read-only. Supplier IDs never go to the reference edit or delete endpoints. The unit directory includes units found on variants. Refresh the branch to reload the supplier and product snapshots. The opt-in tools/brand_read_test.dart compares the displayed sets with live read endpoints using W2_USER and W2_PASSWORD.

The 3D map groups C-1-1, C-1-2 and C-1-3 as horizontal columns of C-1. The same rule applies to O-prefixed addresses. The grouping is per warehouse and uses a copy of the floor plan. Selecting a column still selects its individual shelf address. Existing layout coordinates and stored balances stay unchanged.

Stock count opens the existing product form for missing products and keeps a separate form draft. Registering a product creates no balance. Receive a lot before counting it. The count submission checks that all positions of a split lot are present and lists missing addresses before sending. A successful submission displays the returned report number. A failed submission keeps the draft.

Warehouse 0.4.15 stores one versioned `W2-LOT/1` JSON line in the first counted placement's note when lot, expiry or selling price changes. The line contains the stock, branch, product, variant, warehouse and available receipt IDs plus original and proposed values. The human-readable note follows it. Both count detail endpoints must return the stock ID and the full placement note. The app warns if a submitted proposal cannot be read back. Never resubmit an accepted count. Plain notes on older reports do not authorize receipt edits.

Warehouse checks proposed changes against the original receipt before asking the reviewer to confirm. A successful `POST /warehouse/counts/decision` updates the balance at the original locations. Warehouse then rechecks the receipt, edits it with `POST /in-invoice/` and verifies the returned document by stock ID, including original received quantities, unit costs, report flags and unaffected lines. The receipt handler can recalculate discounts and zero costs. A mismatch leaves the update unconfirmed.

The Go count validator rejects a new destination without an existing stock allocation. Warehouse records a move to an empty shelf in the stock row's `note` as `W2-SHELF/1` followed by JSON. The original allocation carries the counted quantity. When the decision is approved, Warehouse verifies the stock ID, warehouse, shelf and quantity with `GET /warehouse/locations`, applies the move with `POST /warehouse/locations` and reads back the allocations. A zero balance has no shelf allocation.

The decision, receipt edits and moves use separate permissions and transactions. Only a reviewer can use **Check and sync changes** to finish an interrupted update or a decision made in Admin. This skips completed edits and moves and stops on conflicting data.

New product lot numbers use the existing `barCode` field. Both Auto and Save check the shared `GET /product/variant/list` by barcode. Only a confirmed duplicate rejection of an automatic number allows a single retry of that variant. A timeout or ambiguous response never triggers an automatic second save.
