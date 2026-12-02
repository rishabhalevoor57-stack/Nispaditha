# Reporting architecture
- Dashboard inventory summaries, category valuation, and inventory reports use `useInventorySnapshot` and `inventoryMetrics` for branch-scoped authoritative product data; shared reads prevent divergent definitions without changing transaction writes.
- Stock reporting refreshes on product changes, inventory refresh events, page entry, and periodic reads; fallback polling covers environments where database realtime is not enabled.
- SKU registry history without branch ownership is included only in consolidated reporting; branch reports use preserved product history to avoid attributing global SKUs to a branch.
- Bulk inventory vendor headers and supplier-name resolution share a pure utility so parsing and matching stay consistent.
- Active product SKUs are unique within a branch; transfers treat legacy unassigned products as default-branch stock and reuse the matching row on return to prevent split inventory.
- Service-form invoices derive paid and due amounts from an explicit settlement helper so invoice totals and payment receipts reflect only money received.