# Oyudent Warehouse 0.4.22

One Flutter application serves Oyudent and Centech. Login, inventory, product registration, Add with AI, receipts, transfers, stock counts, reference data and warehouse maps share the same screens.

## Windows AI setup in 0.4.22

1. Open the Windows x64 EXE and sign in to the profile you will use.
2. Open **Receipts** or **Add with AI** and click **Install and enable AI** (**AI суулгаж асаах**).
3. Keep Warehouse open. The first setup downloads about 3–4 GB. Allow at least 6 GB of free disk space. On an RTX 3060, close other GPU applications to free 5,200 MiB of video memory. The setup tries CPU if CUDA is unavailable or the GPU test fails.
4. Check for **AI ready · NVIDIA CUDA** or **AI ready · CPU**. Warehouse checks the product translator and runs an invoice recognition test using a generated image. Review invoice lines and translations before saving.

Warehouse enables Qwen3-VL 4B for both invoice reading and product translation on this profile. It starts the local server when needed. No Python, Unsloth Studio, manual model placement or separate CUDA toolkit installation is required. The NVIDIA driver must already work for GPU mode. You can select an existing custom model again after setup. **Check or repair AI** verifies installed files and runs the tests again. If an existing model has a conflicting checksum, the app leaves it untouched. Move that file out of the model folder before retrying.

## Changes in 0.4.21

- Open **Receipts** and select **Negative stock** to review internal POS lots whose invoice numbers start with `NEG-STOCK-`. These read-only records show their current balance, including zero. Regular receipts and the dashboard exclude these lots. You can also filter for them in Activity.

## Changes in 0.4.14

- In Stock count, choose a variant's **Choose lot** button to see the received lots for your branch. Filter by lot, shelf, expiry or price. A barcode shared by several lots opens the chooser. Each shelf keeps its own unfinished count when you switch.
- Select **Count** to check the printed lot, pick an expiry date and enter the selling price with or without VAT. The paired amount uses the app's 10% VAT rate. Enter the quantity and choose **Save to draft**. A count report keeps the original stock ID. The report sends the observed expiry and records lot and net price differences in the shelf note for review. Approval updates quantity and shelf.
- To change receipt details, use **Edit receipt** on the existing lot. The app verifies the stock ID and source receipt, puts the selected line first and requires a separate save. Recount affected drafts after a receipt correction. For unreceived stock, select **Receive new lot** to open a receipt for that variant.

## Changes in 0.4.13

- Stock count (Тооллого) includes the product catalogue, including variants without a balance. Each received lot shows its lot number, expiry and sale price excluding VAT. A dash means a value is missing. A recorded zero price remains zero. A signed-in count requires a received stock record before a quantity can be submitted.
- Use the scan icon beside a product search to enter a barcode or QR code, paste text or scan with a keyboard-style reader and press Enter. On Windows, Camera opens a temporary local page in your default browser. Allow camera access there. Decoding uses bundled ZXing files and the PC receives only the scanned text. The web app requires HTTPS or localhost for camera access.
- Search runs across the loaded results before paging. If the server omitted a product's variants, find the product by name and select Load variants before searching by its barcode. In a transfer, scanning a unique available lot adds it to the draft. Multiple matches require a selection.
- Large lists start at 25 rows. Choose 10, 25, 50 or 100, use the arrows, or select the page number to jump. Counts, invoices and transfers retain draft edits when changing pages.
- Use the calendar or enter YYYY-MM-DD for invoice, transfer and expiry dates. The selected receipt date is stored in the draft and submitted with the invoice.

## Changes in 0.4.12

- Signed-in Activity shows receipt invoices, transfer orders and recent shelf history for the selected branch. Open a document to see its lines. Open a shelf record to see the movement, lot or count. Search by invoice number, product, barcode, REF, lot or shelf. Search uses the details loaded so far.
- The server limits recent shelf history. A warning appears when a source is missing. Use Stock count → Count history for complete count reports and approvals. A shelf move can remain visible even after the lot sells out.
- The signed-in chart counts dated receipt invoices and transfer orders separately. A transfer can also have a receiving invoice. The chart counts documents, so do not add the two series to calculate stock. Use Inventory for balances. Demo mode keeps its local quantity chart.

## Changes in 0.4.11

- The branch selector uses blue for Oyudent and teal for Centech. The dashboard and shelf map use a lighter blue background. Selected shelves remain amber.
- In Warehouses, check the labels below the search box to see where shelf codes and the 3D map are stored. On servers without shared layout editing, refreshing the shelf list keeps your saved local map.
- If the branch shelf list fails to load, use Reload shelves before editing. Submitting a custom code immediately after typing now uses the latest value.

## Changes in 0.4.10

- In Register product, enter the name and select the brand and category. Use Auto beside REF or barcode to fill the current variant. In a connected branch the server generates the barcode. The form no longer asks for a product code.
- Open a label and choose Code 128 or QR code. Select the variant code or the lot when available, then preview and print.
- Receipt summaries show the invoice number and date. Brand search and filtering still work. If the server accepted a receipt but the history has not caught up, refresh Receipts before posting again. An incomplete list can temporarily include previously loaded records for the same branch and session.
- In Stock count, open a lot and select its new shelf before submitting for approval. Review the old and new locations. Approval applies the new placement.
- In Transfers, open a demo transfer or a returned POS order in the sending branch. Select Edit transfer to correct the invoice number, date, quantities and prices. Review both branches and the total before confirming.

## Run in VS Code

Open the folder containing this README and pubspec.yaml. For Windows, run the following in the integrated PowerShell terminal with Flutter and the native Visual Studio C++ desktop tools installed.

```powershell
flutter pub get
flutter run -d windows
```

In VS Code, **Terminal → Run Task → Warehouse: Run Windows build** runs the source checkout with Flutter on your PATH. The Flutter Windows debug configuration uses your source and needs the Flutter extension. The Edge configuration runs a web preview at [127.0.0.1:8799](http://127.0.0.1:8799/). Direct web access depends on the API allowing the browser origin. The Windows application supports the local AI tools.

## Download the Windows EXE

Open [Windows EXE in GitHub Actions](https://github.com/Uuganaa0127/Oyudent-Warehouse-2/actions/workflows/windows.yml), choose the latest successful run, and click the EXE link on the run summary while signed in to GitHub. Save and open the file on a Windows x64 PC. Each push to `main` starts a build. Use **Run workflow** to generate a fresh download for a branch.

## Build the Windows EXE locally

Use PowerShell 7.2 or newer, Flutter 3.50.3, the Visual Studio C++ desktop tools with the x64 redistributable, and the official Node.js 24.24.0 x64 runtime on PATH. From the project root run

```powershell
flutter pub get --enforce-lockfile
flutter build windows --release --no-pub
$exe = ./tools/package-windows.ps1
./tools/verify-windows.ps1 -Path $exe.FullName -CheckWindow
```

The packager writes a single versioned EXE under `build/artifacts`. It checks the embedded files before copying the EXE there. The optional window test launches it twice in a temporary profile and checks that both windows respond. It requires an interactive Windows session.

## Sign in and verify the branch

Sign in with your Oyudent account. The app uses the Warehouse 1.7.3 login and account endpoints, keeps your session in memory and reads the authorized branches, stock, catalog, reference data and invoices. Select a branch using the top-right picker. If several sites have the same name, the picker displays their server IDs. Switching clears the prior balances and loads the selected site. Drafts are kept separately by account and branch. A warning identifies missing catalog or stock data when only part of the download succeeds. A failed load shows a retry action. Sign out from the sidebar.

**Signed-in submissions can change production data.** Use Continue with demo to practice with sample records. Open local AI from the sign-in page works in the local workspace. Open Add with AI from the signed-in sidebar to work with your branch's catalog. Reviewing an AI suggestion or saving an incoming invoice does not submit stock.

## Find a product by brand

1. Choose a brand from the searchable field at the top right of a new receipt or incoming invoice. On a phone this field appears first. Choose a product and then a variant. Product search includes REF and barcode. A scanner can also identify the brand automatically on a blank receipt.
2. If a match is missing, use Add product or Add variant directly in the search list. Registration keeps your brand, invoice number and earlier lines. Saving returns to the original line. A single new variant is selected automatically. If you created several, choose one from the Variant dropdown.
3. Changing a brand asks for confirmation before removing incompatible selections. Scanning another brand leaves the line unchanged. Imported invoices use your selected brand first. If a file includes several recognized brands and no brand is selected or explicitly declared, it can be reviewed as a mixed delivery.
4. Use the Brand filters in Inventory, All products, Receipts, Incoming invoices, Transfers and Stock count. Stock transfers work with available lots. Use the missing-product request during a count if the item is absent.
5. All prices are in whole Mongolian tögrög (MNT). When an imported price is marked with another currency, review the original, convert the amount separately and enter the MNT cost. Online amounts unavailable in MNT are shown with a dash.

## Finding missing catalog data

While signed in, open Reference data and select a group. The table fetches the branch directory directly, keeping its original names, codes, dates and additional fields. Entries sharing a name remain separate. Product registration needs a supplier code from the authorized partner list. Search by code or by English or Mongolian name. Category search also matches a parent category.

All products includes products with zero stock. Opening a product or selecting it on a receipt requests its variants when the summary list has none. If loading fails, use Retry before trying to add a missing variant. A product with no balance can be registered without receiving stock. Use the scan icon on a receipt line to identify a variant by barcode, REF or lot.

## Daily work

- Overview shows low balances, lots expiring within 30 days or already expired, incoming products and recent invoices. Select a row to open its source record. Inventory omits product totals and the stock value column.
- In All products or Inventory, open a product and choose Edit variant. Stock, shelf links and prior invoice details are preserved. The printed label action uses the current variant data.
- Select Product requests beside Add product to review a missing item and its photos. Register the product from that request. Saving resolves the request. Add product opens regular registration independently.
- Unfinished registrations, receipts, transfer carts, counts and map edits stay on this device. Close the form with X or Back and reopen the same workflow in the same branch to continue. Use Discard draft to start over. In the layout editor Cancel explicitly discards changes. Saving or posting clears the relevant draft. Wait for local saving to finish before shutting down the PC.
- Stock count saves draft rows locally. Signed-in staff can request approval for existing stock. Count all shelves for a split lot. The server handles decisions and report history according to the account’s permissions. Receive a new lot before counting it online. Demo counts simulate submission and approval locally.
- The current UI supports whole quantities. It warns if it cannot load a stock row or if the row contains fractional units. Check the server before acting on incomplete results.
- Product requests and incoming invoices are shared with the other devices of the branch when the server supports it. They are saved on this device first and sent when the server is reachable. Incoming invoices shows Not sent yet, a duplicate number, or a change made on another device. If two devices edit the same invoice, the first save is kept and the other edit stays as an unfinished draft. On an older server both stay on this device.

## Review and correct a receipt

Open **Receipts** and select an invoice. The detail window loads its product lines by receipt and branch. Search within a multi-line invoice by product, variant, REF or lot. Use Retry when loading fails. The list search includes lines loaded for that branch.

Choose **Edit invoice** to correct its number, date, quantities, lots, expiry dates and MNT unit costs. For online receipts, check sale prices with and without VAT. Fill any missing sale prices before saving. Product, variant, warehouse and stock identifiers stay attached to each original line. Linked transfers and records missing the required identifiers or original quantities are read-only.

Closing the editor keeps unfinished changes on this device. Discard edits clears them. Confirming a signed-in edit can change the live stock. The app checks the original lines again before submitting and sends one update with the existing invoice ID. If an update is unconfirmed, refresh the invoice and balances before retrying.

## Receipts, transfers and storage

- Select New incoming invoice. Enter a number, choose a brand from the searchable list, select products and variants and enter expected quantities. You can also import invoice text or a file. Save incoming keeps the record in the selected branch. The overview shows the expected products. You can also choose Save as incoming from a new receipt.
- Open Edit & receive on arrival. Check actual quantities, lot, shelf, expiry and cost. Use Save changes to keep waiting, or Confirm receipt to update inventory once and move the invoice to Receipts. Closing the editor keeps unfinished changes on this device. Cancelling a pending invoice leaves stock unchanged.
- Enter cost and prices in MNT. The VAT calculation uses 10%. The receiving form maps each lot to its registered warehouse and shelf IDs. In the event of an unconfirmed save, refresh the server records and check for duplicates before submitting again.
- Transfers lists the invoices between Oyudent and Centech. New transfer creates a pending order to the other company. Stock moves when that order is shipped in POS or admin. If the reply is lost, press Create order again. The same order is returned instead of a second one. Delivered transfers and linked receiving invoices remain read-only.
- Add warehouse and Add shelf send the new names and addresses to the server. Delete shelf removes an empty address on servers with a shared map. The server refuses if the shelf holds stock or is in a pending count, and columns are removed from the last one.
- In Warehouses add a warehouse with an optional address, select it and add shelves. Rotate, zoom or tap a shelf. Search for any product, shelf or lot, then select a result to locate it. All products lists the local catalog including zero balances. Inventory shows branch lots and shelves.
- In Warehouses open Edit layout. Add a shelf, move it by dragging or swap two positions. Set floor and shelf dimensions in centimetres, choose the level count, and use Add wall, Remove wall, Clear walls or Undo. The 3D preview updates with the floor plan. Save layout to apply the changes.
- Enter a number for a new rack and choose 1 to 8 columns, numbered from the left. C-1-1 is Centech, shelf 1, first column. O-1-2 is Oyudent, shelf 1, second column. Each column appears in the receiving and counting lists. Older and custom shelf codes remain valid.
- When a warehouse supplies an integer `layout_version`, Save layout sends the 3D drawing, walls and rack positions to the branch server. Otherwise the saved drawing stays on this device for that account, branch and warehouse. Moving a rack on the map changes the drawing only. To move stock, open a lot in Inventory and use Move stock.
- Reference data uses the server’s supported groups. Weight comes from the variants.

## Product search and translation

On Windows, open **Add with AI → Find products**. Search by name, REF or manufacturer, or paste a public product or catalog link. A brand is optional. Use Run agent for a list of products or links. Select pictures and review descriptions in Drafts. You can add photos manually or export a ZIP containing product details and pictures. Some websites block automatic reading.

Web search uses Node.js 22 or later and an internet connection. If the runtime is missing, Set up web search downloads Node.js 24 from nodejs.org into the local user profile and verifies it before use. It does not require an administrator token. Searches send the brand and query to the search service. Reading product pages requests the selected page and its public images.

In **Add with AI**, choose a translation model such as Qwen3 4B, select GPU or CPU, and turn on **Product AI**. Choose CPU if GPU memory is low. Review the source, English description, Mongolian name, translation, amounts and warnings. Choose Approve translation to teach the app your correction. Exact matches work offline without a GPU. Similar approved examples help the local model translate other products from that brand. This reuses examples without modifying model weights. On Windows, Export training data creates approved JSONL and separate Unsloth train and evaluation files under Documents/Oyudent/Training. The evaluation file stays empty until there are at least five distinct product groups.

Review registration opens the standard product form with the selected photos, REF, size, weight and descriptions. Save product adds it to the shared catalogue. Translation approval and stock receipt are separate actions.

The search, photo extraction and translation modules from the Warehouse AI project run as local workers inside the Windows workflow. The Windows executable contains Node.js 24. For development, install Node.js on your PATH or use the in-app runtime setup. Open Learning to review corrections, update terminology, or import and export reviewed language data as JSON. Review a preview before applying an import. Import approved products reads an earlier Product-data folder containing Approved.json. See [local text model setup](assistant/brand/LOCAL_MODEL.md) for optional Qwen settings.

## Invoice recognition on Windows

Open **Receipts → New receipt** to read a photo or PDF and compare the invoice with the active catalog. No brand is required for import. Registered variants, possible missing variants, new products and ambiguous matches appear separately. Select the correct existing product before adding a variant. Review the prefilled details and save each missing item. Registering does not receive stock. Check every line before confirming receipt.

Local AI is off by default. On a supported PC, turn on the invoice model in Receipts. Product AI has a separate switch. Read photo / PDF accepts JPEG, PNG and unlocked PDF files up to 32 MB and eight pages. This runs on the PC. The model may misread or omit lines. Compare the suggestions with the original, including units, currency and invoice totals. Review text displays the extraction and the separate Windows OCR text when available. Do not post until every row is accounted for.

The app downloads pinned llama.cpp b13677 Windows x64 binaries from GitHub and Qwen3-VL 4B Instruct Q4_K_M with the Q8 vision projector from Qwen on Hugging Face. It checks the SHA-256 digests before use. The runtime stays under %LOCALAPPDATA%/Oyudent/Warehouse/ai and the model under %USERPROFILE%/Oyudent-AI/Models/Qwen3-VL-4B. Setup does not change the system PATH. OCR and manual entry remain available.

If the model is off or unavailable, Windows OCR can still read text. The review compares independently readable invoice lines with AI output. Check flagged rows against the original document and correct them before confirming. Other formats may need manual edits. Phones, tablets and browsers without the Windows runtime use manual entry or pasted text. Device data stays local.

For structured input, use a header line beginning with Invoice, an optional Brand line and one row per product in this order.

```text
Invoice: INV-4058
Brand: VITA
YZ-ST-A2-18 | VITA YZ ST Multicolor | 6 | A971 | 2028-05-11 | 485000 MNT
VM9-A2-12 | Ceramic powder | 8 | A974 | 2028-08-20 | 28000 MNT
```

The packaged EXE includes the assistant scripts, Node.js and the Visual C++ runtime. It extracts to a versioned directory under `%LOCALAPPDATA%\Oyudent\WarehouseFlutter` on first launch. The reader uses Windows PowerShell and WinRT OCR. Optional translation and invoice models stay on the device.

## Local invoice learning on Windows

Turn on **Local AI**, then **Invoice matching** to opt in. A built-in CPU matcher works without Python. A compatible existing CUDA PyTorch installation can accelerate it. OY_TRAIN_PYTHON can point to a compatible Python executable.

After reviewing the extracted product lines, select Learn reviewed matches, or post a reviewed receipt while learning is enabled. The app keeps up to 256 distinct supplier product names and codes with the selected variant ID. Later confirmations replace earlier mappings. Only structured rows with a selected variant and no pending disagreement qualify.

The local matcher learns a small kernel classifier from text features. Qwen and Gemma remain unchanged. For an unrecognized line, the app offers a learned suggestion when scores are sufficiently distinct. Select the suggestion to use it. The model never posts stock. History shows saved matches, Train now retrains and Swap with previous model reverses a training update. When enough examples exist, the display compares the trained matcher and nearest text similarity on held-out examples. Small samples cannot establish real-world accuracy. Turning learning off stops training and suggestions and keeps the local history. Reset demo removes local training data along with both branches.


## Data and tests

Demo data stays in %APPDATA%/Oyudent/WarehouseDemo/v47.json, with read support for older snapshots. Signed-in drafts, approved language data and local maps use separate account files under the accounts-v47 subfolder. Signing out removes the active session and detaches server balances from the screens. A browser stores its local notes in IndexedDB.

The new dashboard uses [the API client](API-COVERAGE.md) and Flutter data adapters. No old warehouse dashboard, AI web editor, separate localhost server or old project checkout is required.

```powershell
flutter test
dart analyze lib test
node --test test/brand_reader_test.mjs
```

API tests use mock responses. The optional hardware and filesystem tests require a separate opt-in. No live account or stock update is needed to run the test suite.

