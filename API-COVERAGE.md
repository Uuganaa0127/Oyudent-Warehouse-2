# Oyudent warehouse API coverage

The new Flutter interface uses the Warehouse 1.7.3 API contracts. `lib/warehouse_api.dart` handles the admin endpoints. `lib/connected_warehouse.dart` maps server IDs to products, variants and shelf balances. `lib/connected_actions.dart` validates catalog and receipt submissions, and `lib/invoice_api.dart` reads receipt and transfer history. All screens use the same Flutter app and sign-in session.

This inventory describes client methods. Each screen decides which actions to expose, and Oyudent checks the signed-in account's permissions. The tests use an HTTP mock and do not certify live credentials, account permissions or production writes.

## Connection and session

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
| GET `/order/detail/{id}` | `orderDetails` | Normalize `items`, `lines` or `products` to `items` |
| POST `/order/` | `updateReturnedTransfer` | Update an existing returned transfer with its original POS order ID and sending branch after confirmation |
| POST `/order/` | `createTransfer` | Creates a pending order for the other company. `requestId` makes a retry return the first order |
| GET `/order/internal-transfer/list` | `internalTransfers` | Account-level POS comparisons between branches |
| GET `/in-invoice/list` | `receipts` | Receiving branch owns each invoice, including one linked to another branch's order |
| GET `/in-invoice/stock-detail/list` | `stockDetails` | Optional `in_invoice_id` for lines of a selected receipt |
| POST `/in-invoice/` | `saveReceipt` | Optional `id`, `branchId`, `invoice_number`, `in_invoice_date` and `list` |
| GET `/warehouse/counts` | `counts` | Count history or report detail by `id` |
| POST `/warehouse/counts` | `submitCount` | Array of `stock_id`, optional `placements` (per-shelf expected, counted and note) or legacy `location_id`, `expected`, `counted`, optional `expiration_date` and UTC `at` |
| GET `/warehouse/counts/review` | `reviewCounts` | Reports available to the reviewer or detail by `id` |
| POST `/warehouse/counts/decision` | `decideCount` | `id`, `action` set to `approved` or `rejected`, and `reason` |

Opening a received invoice runs a detail query with both `in_invoice_id` and `branch_id`. The editor requires complete original line identities and uses `first_quantity` for the received amount. The pre-save query checks for changes to the original details. Updates post the existing invoice `id` and each original `stock_id` without resubmitting shelf placements. Linked receiving records remain read-only. Edit the corresponding returned order from Transfers.

A receipt item groups `product_id`, `product_variant_id`, `unit_cost`, `net_unit_price`, `gross_unit_price` and `expiration_date`. Each item contains `lines` with `warehouse_id`, `quantity`, `batch_number` and optional `placements`, `stock_id` and `include_in_stock_report`. The client sets the branch on the header and each item. The original project uses POS reads for intercompany transfers. It did not expose an admin route for creating POS sales or deleting remote shelves.

## Warehouse server features

| Method and route | Client | Behavior |
| --- | --- | --- |
| GET and POST `/warehouse-api/box-requests` | `boxRequests` | Branch inbox, details, submission and role-controlled actions handled by `tools/box_inbox.py` |
| GET and POST `/warehouse-api/counts` | `archivedCounts`, `archiveCount` | Older per-user SQLite count archive with `product`, `detail`, `expected`, `counted`, `at`, `key`. Saving an archive does not change stock |

Server-only inbox and archive calls are disabled on direct admin connections. The server verifies the account and branch. Active count submission and approval always use the upstream `/warehouse/counts` routes.

## Connected screens

The signed-in Overview, Inventory, All products, Receipts, Transfers, Warehouses, Stock count and Reference data screens use the selected branch. Incoming invoices are shared through the server and fall back to this device on older servers. Layouts are versioned on the server. Older servers without layout_version retain local storage. New warehouse records and shelf addresses use the API. A new transfer creates a pending order, which is shipped in POS or admin. Only the sending branch can edit a returned order. The app reloads its details to check for conflicts before saving. A missing server endpoint cannot be replaced by a local balance change. The approval importer is read-only and does not start another app.

## Verification

Run `flutter test --no-pub test/warehouse_api_test.dart` and `dart analyze lib/warehouse_api.dart lib/warehouse_api_paging.dart test/warehouse_api_test.dart`. Tests cover route and payload contracts, multipart forms, Unicode, branch isolation, linked receipt ownership, page retries, malformed responses, expired sessions, server-only guards and uncertain writes. The client never follows pagination URLs supplied in a response. It requests additional pages from the original route and rejects incomplete results if a clean restart fails.


## Directory and count behavior

The manufacturer directory keeps editable PRODUCT_MANUFACTURER rows. It adds distinct supplier and catalog names from the current branch snapshot, each labelled with its source and read-only. Supplier IDs never go to the reference edit or delete endpoints. The unit directory includes units found on variants. Refresh the branch to reload the supplier and product snapshots. The opt-in tools/brand_read_test.dart compares the displayed sets with live read endpoints using W2_USER and W2_PASSWORD.

The 3D map groups C-1-1, C-1-2 and C-1-3 as horizontal columns of C-1. The same rule applies to O-prefixed addresses. The grouping is per warehouse and uses a copy of the floor plan. Selecting a column still selects its individual shelf address. Existing layout coordinates and stored balances stay unchanged.

Stock count opens the existing product form for missing products and keeps a separate form draft. Registering a product creates no balance. Receive a lot before counting it. The count submission checks that all positions of a split lot are present and lists missing addresses before sending. A successful submission displays the returned report number. A failed submission keeps the draft.
