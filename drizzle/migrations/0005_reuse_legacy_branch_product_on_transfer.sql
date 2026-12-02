CREATE OR REPLACE FUNCTION public.transfer_product_to_branch(p_product_id uuid, p_to_branch_id uuid, p_quantity integer, p_transfer_date timestamp with time zone DEFAULT now(), p_remarks text DEFAULT NULL::text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path TO 'public'
AS $function$
DECLARE
  v_source public.products%ROWTYPE;
  v_dest_id uuid;
  v_from_branch uuid;
  v_default_branch uuid;
  v_transfer_id uuid;
  v_from_name text;
  v_to_name text;
BEGIN
  IF p_quantity IS NULL OR p_quantity < 1 THEN
    RAISE EXCEPTION 'Transfer quantity must be at least 1';
  END IF;
  IF p_to_branch_id IS NULL THEN
    RAISE EXCEPTION 'Destination branch is required';
  END IF;

  SELECT * INTO v_source FROM public.products WHERE id = p_product_id FOR UPDATE;
  IF v_source.id IS NULL THEN RAISE EXCEPTION 'Source product not found'; END IF;
  IF COALESCE(v_source.quantity, 0) < p_quantity THEN
    RAISE EXCEPTION 'Insufficient stock. Available: %, requested: %', COALESCE(v_source.quantity, 0), p_quantity;
  END IF;

  SELECT id INTO v_default_branch FROM public.branches WHERE is_default LIMIT 1;
  v_from_branch := v_source.branch_id;
  IF v_from_branch IS NULL THEN
    v_from_branch := v_default_branch;
  END IF;
  IF v_from_branch = p_to_branch_id THEN
    RAISE EXCEPTION 'Source and destination branch must be different';
  END IF;

  SELECT name INTO v_from_name FROM public.branches WHERE id = v_from_branch;
  SELECT name INTO v_to_name FROM public.branches WHERE id = p_to_branch_id;

  -- A NULL branch_id is legacy stock at the default branch. Prefer an explicit
  -- branch row when present, otherwise reuse that legacy row on a return.
  SELECT id INTO v_dest_id
    FROM public.products
    WHERE sku = v_source.sku
      AND deleted_at IS NULL
      AND (
        branch_id = p_to_branch_id
        OR (p_to_branch_id = v_default_branch AND branch_id IS NULL)
      )
    ORDER BY CASE WHEN branch_id = p_to_branch_id THEN 0 ELSE 1 END, created_at, id
    LIMIT 1
    FOR UPDATE;

  IF v_dest_id IS NOT NULL THEN
    UPDATE public.products
      SET quantity = quantity + p_quantity, updated_at = now()
      WHERE id = v_dest_id;
  ELSE
    INSERT INTO public.products (
      sku, name, description, category_id, metal_type, purity, weight_grams,
      quantity, purchase_price, selling_price, making_charges, supplier_id,
      gst_percentage, low_stock_alert, image_url, type_of_work, bangle_size,
      date_ordered, price_per_gram, status, mrp, purchase_price_per_gram,
      purchase_making_charges, pricing_mode, branch_id, is_list_price,
      date_of_making, strings_count
    ) VALUES (
      v_source.sku, v_source.name, v_source.description, v_source.category_id,
      v_source.metal_type, v_source.purity, v_source.weight_grams, p_quantity,
      v_source.purchase_price, v_source.selling_price, v_source.making_charges,
      v_source.supplier_id, v_source.gst_percentage, v_source.low_stock_alert,
      v_source.image_url, v_source.type_of_work, v_source.bangle_size,
      v_source.date_ordered, v_source.price_per_gram, v_source.status, v_source.mrp,
      v_source.purchase_price_per_gram, v_source.purchase_making_charges,
      v_source.pricing_mode, p_to_branch_id, v_source.is_list_price,
      v_source.date_of_making, v_source.strings_count
    )
    ON CONFLICT (sku, branch_id) WHERE deleted_at IS NULL AND branch_id IS NOT NULL
    DO UPDATE SET quantity = public.products.quantity + EXCLUDED.quantity, updated_at = now()
    RETURNING id INTO v_dest_id;
  END IF;

  UPDATE public.products
    SET quantity = quantity - p_quantity, updated_at = now()
    WHERE id = p_product_id;

  INSERT INTO public.branch_stock_transfers (
    product_id, sku, product_name, from_branch_id, to_branch_id, quantity,
    transfer_date, remarks, status, destination_product_id, transferred_by
  ) VALUES (
    p_product_id, v_source.sku, v_source.name, v_from_branch, p_to_branch_id,
    p_quantity, COALESCE(p_transfer_date, now()), p_remarks, 'completed', v_dest_id, auth.uid()
  ) RETURNING id INTO v_transfer_id;

  INSERT INTO public.stock_history (product_id, quantity_change, type, reason, reference_id, created_by)
  VALUES (p_product_id, -p_quantity, 'out',
    'Branch transfer to ' || COALESCE(v_to_name, 'Unknown'), v_transfer_id, auth.uid());
  INSERT INTO public.stock_history (product_id, quantity_change, type, reason, reference_id, created_by)
  VALUES (v_dest_id, p_quantity, 'in',
    'Branch transfer from ' || COALESCE(v_from_name, 'Unknown'), v_transfer_id, auth.uid());

  RETURN jsonb_build_object(
    'transfer_id', v_transfer_id,
    'destination_product_id', v_dest_id,
    'from_branch', v_from_name,
    'to_branch', v_to_name
  );
END;
$function$;