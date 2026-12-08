**Goal:** Invoices are uploaded to S3 after they are generated.

**Acceptance criteria**

- [ ] `uploadInvoice(id, pdf)` puts the PDF at `invoices/<id>.pdf` in the bucket from `INVOICE_BUCKET`.
- [ ] The S3 client is created once and reused.
- [ ] A unit test covers the object key with a mocked client.
