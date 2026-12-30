# Warehouse 2 ба Admin Backend

## Нэвтрүүлэх дараалал

1. PostgreSQL-ийн нөөц хуулбар, staging орчныг бэлдээд Admin Backend-ийг түрүүлж шинэчилнэ. Эхлэхэд shelves.Install нь warehouse_layout, warehouse_branch_access хүснэгт, stock_location_movement-ийн report_id, location_id баганыг нэмнэ. Хуучин тайлан, үлдэгдлийг дахин тооцохгүй.
2. Route permission sync хийгдсэнийг шалгаж зураглал засах ажилтанд PUT /api/v1/warehouse/:id/layout эрх олгоно. GET /api/v1/warehouse/locations нь зураглалыг хамт өгнө. GET /api/v1/warehouse/:id/layout нь тусдаа уншихад зориулагдсан.
3. Тооллого илгээх, хянах, шийдвэрлэх эрхийг тус бүрээр удирдана. SUPER_ADMIN бүх идэвхтэй салбарыг харна. Бусад ажилтны warehouse_branch_access(user_id,branch_id) мөрүүд байгаа бол зөвхөн тэр салбаруудыг зөвшөөрнө. Мөр байхгүй үед идэвхтэй admin_users.branch_code нь branch.code-той яг таарах ёстой. Тохироогүй дансанд UUID-аар харгалзуулж эрх олгоно. Сүүлийн тусгай эрхийг устгавал үндсэн кодын дүрэм дахин үйлчилнэ.
4. Warehouse 2-ыг дараа нь шинэчилнэ. Хуучин backend placements задаргааг үл тоодог тул клиент түрүүлж нэвтрүүлбэл тавиур тус бүрийн тоо засагдахгүй. Шинэ задаргаатай хүлээгдэж буй тайланг хуучин backend-ээр батлахгүй. Буцаах шаардлагатай үед эхлээд батлах үйлдлийг зогсооно.
5. Windows клиент admin API-г шууд дуудна. WAREHOUSE_SERVER=true горим ашиглавал прокси дээр PUT хүсэлт, шинэ зам болон query параметрүүд дамжиж буйг шалгана.

Салбарын кодоор автоматаар холбогдохгүй дансыг дараах унших хүсэлтээр шалгаж болно. SUPER_ADMIN-д тусгай холболт шаардлагагүй.

```sql
SELECT u.id, u.username, u.branch_code
FROM admin_users u
WHERE u.deleted_at IS NULL AND u.is_active
  AND coalesce(u.role_code,'') <> 'SUPER_ADMIN'
  AND NOT EXISTS (SELECT 1 FROM warehouse_branch_access g WHERE g.user_id=u.id)
  AND NOT EXISTS (SELECT 1 FROM branch b WHERE b.deleted_at IS NULL AND b.code=u.branch_code AND b.code<>'');
```

## Тооллого ба үлдэгдэл

POST /warehouse/counts нь нэг stock_id-д нэг мөр хүлээн авна. Тавиур бүрийн задаргаа inventory_count.lines JSONB дотор нэг тайлангийн бүрэн агшин болж хадгалагдана. location_id нь null бол байршилгүй үлдэгдэл. Хуучин нэг тавиурын location_id болон нийт дүнгийн хүсэлтийг дэмжинэ.

```json
[{"stock_id":"<stock-uuid>","expected":10,"counted":10,"at":"2026-12-23T11:00:00Z",
  "placements":[
    {"location_id":"<shelf-a-uuid>","expected":6,"counted":4,"note":"Дахин шалгасан"},
    {"location_id":"<shelf-b-uuid>","expected":4,"counted":6}
  ]}]
```

- Сервер салбар, агуулах, тавиур, анхны тоо, давхардал, нийлбэрийг шалгана. Давхар батлалт эсвэл анхны тоо өөрчлөгдвөл 409, буруу нийлбэрт 422 өгнө.
- Батлахдаа эхлээд тайлан, лот, байрлалуудыг түгжинэ. Өмнөх хуваарилалтыг тухайн transaction дотор түр чөлөөлж, нийт зөрүүг нэг удаа бүртгэсний дараа тоолсон байрлалыг сэргээнэ. Алдаа гарвал бүх өөрчлөлт буцна.
- Жишээнд нийт 10 хэвээр. Тавиурын түүх өөрчлөгдөж, орлого зарлагын бичилт үүсэхгүй. Харин нийт 10-аас 8 болбол 2 ширхэг зарлага тухайн лотын өртгөөр бүртгэгдэнэ. Татгалзсан тайлан үлдэгдэлд нөлөөлөхгүй.
- GET /warehouse/counts/review дээр branch_id заавал шаардлагагүй. Өгөөгүй үед эрхтэй салбаруудын тайланг буцаана. Дэлгэрэнгүйд report_id, branch_id, reviewer, reason, placements байна.
- Хугацаа, тэмдэглэл тайланд хадгалагдана. Зөвхөн `POST /warehouse/counts/decision` дуудахад борлуулалтын үнэ, доод нөөц, орлогын баримтын дуусах хугацаа өөрчлөгдөхгүй.
- Warehouse 0.4.15 хувилбарт цувралын дугаар, дуусах хугацаа, борлуулах үнийн засварыг `placements[].note` дотор `W2-LOT/1` тэмдэглэгээтэй хадгална. Тайлангийн дэлгэрэнгүйд `stock_id` болон тэмдэглэлийг бүрэн буцаах шаардлагатай. Warehouse дээр баталсны дараа эх падааныг `POST /in-invoice/` хүсэлтээр тусад нь засаж, дахин уншиж шалгана. Падаан засах эрх шаардлагатай.
- Admin сайтаар баталсан эсвэл падааны засвар амжилтгүй болсон бол Warehouse дотор **Тооллого → Тооллогын түүх → Тооллого хянах** хэсгээс баталсан тайлангаа нээгээд **Падааны засварыг шалгаж шинэчлэх** товчийг дарна. Тооллогыг дахин батлахгүй. Хуучин тайлангийн энгийн тэмдэглэлээр падаан засахгүй.

## Сонгосон лот ба салбар хоорондын шилжүүлэг

- `POST /order/` мөр бүрт `stockId` (in_invoice_stock.id) авна. Өгөөгүй бол `[WH2:1:…]` тэмдэглэл, дараа нь `inInvoiceId`-аар ганц лот олдвол түүнийг хэрэглэнэ. Лот бараа, хувилбар, агуулах, салбартайгаа таарахгүй бол 409, захиалга хадгалагдахгүй.
- `POST /order/:id/ship` сонгосон лотоос л хасна. Үлдэгдэл хүрэхгүй, хугацаа дууссан, лот өөрчлөгдсөн бол 409 өгч юу ч хөдөлгөхгүй. Лотгүй мөрийг эхэлж орсноос нь хасна.
- 409 хариуны `data`: `code` (`INSUFFICIENT_STOCK`, `LOT_EXPIRED`, `LOT_CHANGED`, `DESTINATION_WAREHOUSE`), `stock_id`, `batch_number`, `available`, `required`, `can_override`. Ажилтанд харуулах тайлбар `errors[0]`-д байна.
- `POST /order/:id/ship/negative` нь зөвхөн борлуулалтад, `reason` заавал. `POST_API_V1_ORDER_ID_SHIP_NEGATIVE` эрхийг хэнд ч автоматаар олгохгүй. SUPER_ADMIN-аас бусдад админаас гараар олгоно.
- `POST /order/:id/ship` шилжүүлгийн барааг зөвхөн илгээгчээс хасна. Төлөв `ORDER_STATUS_SHIPPING`, `transfer_state=IN_TRANSIT` болж, орлого хүлээн авах хүртэл үүсэхгүй.
- `POST /order/:id/receive` хүлээн авсан тоог бүртгэнэ. Илгээсэн мөр бүрийг оруулна, ирээгүй бараанд 0. Авсан тоо л TR- орлогоор үлдэгдэлд орж, төлөв `ORDER_STATUS_DELIVERED` болно. Дутуу эсвэл өөр лот ирвэл `DIFFERENT`. Өөр лот ирсэн ч үлдэгдэл илгээсэн лотоор орох тул тусад нь засна.
- Ижил `requestId` давтвал хадгалсан үр дүнг буцаана. Өөр `requestId`-аар дахин хүлээн авбал 409 `ALREADY_RECEIVED`. Илгээснээс их, бүгд 0, дутуу мөртэй бол 422.
- `POST /order/change-status` илгээсэн шилжүүлэгт зөвхөн `ORDER_STATUS_DELIVERED` авна. Энэ нь бүгдийг бүрэн хүлээн авсан гэсэн үг бөгөөд хүлээн авах эрх шаардана. Өмнөх серверээр илгээсэн шилжүүлгийн орлого аль хэдийн орсон тул зөвхөн төлөв өөрчлөгдөнө. Зарлага гараагүй шилжүүлгийг `SHIPPING`, `DELIVERED` болгохгүй.
- `GET /order/list` дээр `transfer_state` (шүүж болно), `shipped_at`, `shipped_by_name`, `received_at`, `received_by_name`. `GET /order/detail/:id` дээр `transfer_receive_supported=true`, илгээсэн шилжүүлэгт `transfer.lines[]` (`sent`, `received`, `short`).
- `POST_API_V1_ORDER_ID_RECEIVE` эрхийг зарлага гаргадаг болон орлого бүртгэдэг роль бүрт эхлэхэд автоматаар олгоно.
- TR- орлого гарсан лот бүрээр мөр үүсгэж, цувралын дугаар, дуусах хугацаа, тоог хадгална. Oyudent-ийн орлого Оймон, Centech-ийн орлого River Garden агуулахад орно. Нэрээр нь яг нэг агуулах олдохгүй бол 409.
- `GET /order/detail/:id` дээр `transfer_lots_supported=true`, мөр бүрт `stock_id`, `batch_number` нэмэгдсэн.
- Эхлэхэд `order_item.in_invoice_stock_id` багана нэмэгдэнэ. `order_transfer`, `order_transfer_line` хүснэгт үүснэ. Өмнөх захиалга, орлогыг өөрчлөхгүй. Хуучин Warehouse хүлээн авсан агуулахыг өөр гэж «зөрүүтэй» харуулах тул сервертэй хамт шинэчилнэ.

```json
{"requestId":"<uuid>","receiver":"Бат","lines":[{"id":"<transfer.lines[].id>","quantity":"2","batchNumber":""}]}
```

## Бусад API

- GET /order/get-available-stocks?only_received=1 нь хүчинтэй орлоготой мөр, stock_id, is_virtual=false, хугацаагүй бол null өгнө. Орлогын дэлгэрэнгүй харах эрхтэй үед unit_cost, extra_cost_per_unit нэмэгдэнэ. POS-ийн үндсэн хүсэлт хэвээр.
- GET /warehouse/locations нь lot_quantity, location_quantity, хаяг, layout_version, layout, салбарын ID бүхий түүхийг өгнө. Өмнөх qty, quantity талбарууд хэвээр.
- Бараа, хувилбар, нийлүүлэгч, лавлахын жагсаалтыг дундын сангаас уншина. no_paginate=1 үед нэг хуудсанд бүх мөр ирнэ. Хоосон бол items=[], өгөгдлийн сангийн алдаа бол HTTP 500.
- Зураглал агуулахын ID-аар хадгалагдана. version=0 нь анхны хадгалалт. Тор, хана, тавиурын хэмжээ, давхар, shelf_ids бүрэн ирэх ёстой. Хуучирсан хувилбарыг 409-өөр буцаана. Зураглал засахдаа идэвхтэй тавиур устгахгүй. Тавиур шинээр бүртгэх болон зураглал хадгалах нь тусдаа хүсэлт тул зөрчил гарвал шинэчилж, бүртгэгдсэн тавиурыг дахин үүсгэхгүй.
- Warehouse 2-ын одоогийн тооллогын дэлгэц бүхэл ширхэг ашигладаг. Бутархай тоо хэмжээг тоймлож батлахгүй. POS салбар хоорондын шилжүүлгийг унших горимоор харуулна.

## Шалгалт

Тусгаарласан PostgreSQL дээр WAREHOUSE_TEST_DSN-ийг тохируулж admin-back дотроос дараах тестүүдийг ажиллуулна. Тест бүр түр schema үүсгээд transaction-аа буцаана. Үлдэгдлийн үндсэн trigger-ийг тестийн сангийн receipt_delta загварчилдаг.

```sh
go test -count=1 ./pkg/handlers/... ./pkg/core/stockreport ./pkg/core/utils/stockTxn ./pkg/core/shelves ./pkg/core/utils/pagination
```

Warehouse 2 дотроос flutter analyze болон flutter test ажиллуулна. Салбарын бодит үлдэгдлийг зөвхөн уншиж тулгах нэмэлт тест tools/live_read_test.dart нь W2_USER, W2_PASSWORD орчны хувьсагч ашиглана.

## Warehouse 2 → Admin Front → PostgreSQL нэгдсэн тест

Төслүүд нэг хавтсанд admin-back, admin-front, Oyudent-Warehouse-2 нэрээр байрласан байна. Flutter болон Admin Front-ийн хамаарлууд суусан, Node орчинд esbuild, jsdom ашиглах боломжтой байна. W2_JSDOM-д jsdom модулийн абсолют замыг зааж болно. Эсвэл admin-front дотроос jsdom шууд олддог бол хувьсагч шаардлагагүй.

Зөвхөн тусгаарласан тестийн PostgreSQL ашиглаж WAREHOUSE_TEST_DSN тохируулна. admin-back дотроос ажиллуулна.

```sh
W2_FLOW=1 go test -timeout 180s -count=1 -v -run '^TestWarehouse2AdminFlow$' ./pkg/handlers/in_invoice
```

Тест Flutter дээр тоолсон тоог бэлдэж, StockCountPage-ийн илгээх товчийг дарна. Admin Front-ийн inventory-counts хуудсыг jsdom дотор нээж, тавиур бүрийн тоог шалгаад батлах болон шийдвэр хадгалах товчийг дарна. Бодит Go handler-ууд localhost-оор хүсэлт авна. Нэвтрэлт, хэрэглэгчийн эрх, лавлахын хариуг тестийн өгөгдлөөр орлуулна. PostgreSQL дээрх тайлангийн Preview, гүйлгээний өртөг, тавиур, хяналтын лот, хөдөлгөөний түүхийг тулгаж, Warehouse 2 дээр дахин уншина. Тайланг гаднын систем рүү илгээхгүй.
