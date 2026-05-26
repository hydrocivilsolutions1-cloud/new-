-- BookHive Database Schema Setup Script
-- Copy and run these queries in your Supabase SQL Editor (https://supabase.com)

-- =========================================================================
-- 1. Enable Required Extensions
-- =========================================================================
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- =========================================================================
-- Helper Security function to check admin roles
-- =========================================================================
CREATE OR REPLACE FUNCTION public.is_admin(user_id uuid)
RETURNS boolean AS $$
BEGIN
  RETURN EXISTS (
    SELECT 1 FROM public.profiles 
    WHERE id = user_id AND role = 'admin'
  );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- =========================================================================
-- 2. Create Profiles Table
-- =========================================================================
CREATE TABLE IF NOT EXISTS public.profiles (
  id UUID REFERENCES auth.users ON DELETE CASCADE PRIMARY KEY,
  email TEXT NOT NULL,
  full_name TEXT,
  role TEXT DEFAULT 'buyer' CHECK (role IN ('buyer', 'seller', 'admin')),
  whatsapp TEXT,
  created_at TIMESTAMP WITH TIME ZONE DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- Enable RLS on profiles
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

-- Profiles Policies
CREATE POLICY "Profiles are viewable by everyone" ON public.profiles
  FOR SELECT USING (true);

CREATE POLICY "Users can update their own profile" ON public.profiles
  FOR UPDATE USING (auth.uid() = id);

CREATE POLICY "Admins can do everything on profiles" ON public.profiles
  FOR ALL USING (public.is_admin(auth.uid()));

-- =========================================================================
-- 3. Create Books Table
-- =========================================================================
CREATE TABLE IF NOT EXISTS public.books (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  seller_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE NOT NULL,
  title TEXT NOT NULL,
  author TEXT NOT NULL,
  description TEXT,
  price NUMERIC NOT NULL CHECK (price >= 0),
  book_type TEXT NOT NULL CHECK (book_type IN ('digital', 'physical')),
  cover_url TEXT,
  file_url TEXT,
  stock INTEGER DEFAULT 0,
  created_at TIMESTAMP WITH TIME ZONE DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- Enable RLS on books
ALTER TABLE public.books ENABLE ROW LEVEL SECURITY;

-- Books Policies
CREATE POLICY "Books are viewable by everyone" ON public.books
  FOR SELECT USING (true);

CREATE POLICY "Sellers can list books" ON public.books
  FOR INSERT WITH CHECK (
    auth.uid() = seller_id AND 
    EXISTS (
      SELECT 1 FROM public.profiles 
      WHERE id = auth.uid() AND role = 'seller'
    )
  );

CREATE POLICY "Sellers can update their own books" ON public.books
  FOR UPDATE USING (auth.uid() = seller_id);

CREATE POLICY "Sellers can delete their own books" ON public.books
  FOR DELETE USING (auth.uid() = seller_id);

CREATE POLICY "Admins can do everything on books" ON public.books
  FOR ALL USING (public.is_admin(auth.uid()));

-- =========================================================================
-- 4. Create Orders Table
-- =========================================================================
CREATE TABLE IF NOT EXISTS public.orders (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  buyer_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  book_id UUID REFERENCES public.books(id) ON DELETE SET NULL,
  seller_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  amount NUMERIC NOT NULL,
  commission_amount NUMERIC NOT NULL,
  seller_amount NUMERIC NOT NULL,
  status TEXT DEFAULT 'pending' CHECK (status IN ('pending', 'completed', 'failed')),
  payment_reference TEXT UNIQUE NOT NULL,
  customer_email TEXT NOT NULL,
  delivery_address TEXT,
  created_at TIMESTAMP WITH TIME ZONE DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- Enable RLS on orders
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;

-- Orders Policies
CREATE POLICY "Users can view their own orders" ON public.orders
  FOR SELECT USING (auth.uid() = buyer_id OR auth.uid() = seller_id);

CREATE POLICY "Anyone can insert orders during checkout" ON public.orders
  FOR INSERT WITH CHECK (true);

CREATE POLICY "Admins can do everything on orders" ON public.orders
  FOR ALL USING (public.is_admin(auth.uid()));

-- =========================================================================
-- 4.5. Create Payout Requests Table
-- =========================================================================
CREATE TABLE IF NOT EXISTS public.payout_requests (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  seller_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE NOT NULL,
  amount NUMERIC NOT NULL CHECK (amount > 0),
  payment_method TEXT NOT NULL CHECK (payment_method IN ('Airtel Money', 'Mpamba', 'Bank Transfer')),
  payment_details TEXT NOT NULL,
  status TEXT DEFAULT 'pending' CHECK (status IN ('pending', 'completed', 'rejected')),
  created_at TIMESTAMP WITH TIME ZONE DEFAULT timezone('utc'::text, now()) NOT NULL
);

-- Enable RLS
ALTER TABLE public.payout_requests ENABLE ROW LEVEL SECURITY;

-- Policies
CREATE POLICY "Sellers can view their own payout requests" ON public.payout_requests
  FOR SELECT USING (auth.uid() = seller_id);

CREATE POLICY "Sellers can insert their own payout requests" ON public.payout_requests
  FOR INSERT WITH CHECK (auth.uid() = seller_id);

CREATE POLICY "Admins can manage all payout requests" ON public.payout_requests
  FOR ALL USING (public.is_admin(auth.uid()));

-- =========================================================================
-- 5. Create Storage Buckets and Policies
-- =========================================================================
-- Note: Make sure to create these two buckets in Supabase Storage UI first:
--   1. 'book-covers' (Public bucket)
--   2. 'digital-books' (Private bucket)

-- Storage Policy: Allow anyone to view cover images
-- (This policy applies to objects under the 'book-covers' bucket)
CREATE POLICY "Allow public read on cover images" ON storage.objects
  FOR SELECT USING (bucket_id = 'book-covers');

CREATE POLICY "Allow sellers to upload cover images" ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'book-covers' AND
    auth.uid() IS NOT NULL
  );

-- Storage Policy: Allow digital book downloads only if purchased or seller
-- (This policy applies to objects under the 'digital-books' bucket)
CREATE POLICY "Secure digital book download" ON storage.objects
  FOR SELECT USING (
    bucket_id = 'digital-books' AND (
      -- Is the seller of this book
      auth.uid() = (
        SELECT seller_id FROM public.books 
        WHERE id::text = storage.foldername(name)[1]
      )
      OR
      -- Has a completed purchase for this book
      EXISTS (
        SELECT 1 FROM public.orders 
        WHERE buyer_id = auth.uid() 
          AND book_id::text = storage.foldername(name)[1] 
          AND status = 'completed'
      )
    )
  );

CREATE POLICY "Allow sellers to upload digital books" ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'digital-books' AND
    auth.uid() IS NOT NULL
  );

CREATE POLICY "Admins can manage all storage objects" ON storage.objects
  FOR ALL USING (public.is_admin(auth.uid()));

-- =========================================================================
-- 6. Create RPC Function to Complete/Verify Payments
-- =========================================================================
CREATE OR REPLACE FUNCTION public.complete_order(ref_id text)
RETURNS boolean AS $$
DECLARE
  order_row public.orders%ROWTYPE;
BEGIN
  -- 1. Find the pending order matching the payment reference
  SELECT * INTO order_row 
  FROM public.orders 
  WHERE payment_reference = ref_id AND status = 'pending';
  
  IF NOT FOUND THEN
    RETURN false;
  END IF;

  -- 2. Update order status to completed
  UPDATE public.orders
  SET status = 'completed'
  WHERE payment_reference = ref_id;

  -- 3. If it's a physical book, decrement the stock
  UPDATE public.books
  SET stock = stock - 1
  WHERE id = order_row.book_id 
    AND book_type = 'physical' 
    AND stock > 0;

  RETURN true;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;
