with Interfaces.C;
with System;
package body Components is
   use type Interfaces.C.int;
   use type U8;
   use type U64;
   Domain : constant String := "stone:qemu-virt:dev:motd:v1";
   Policy : constant String := "stone:qemu:dev:motd:boot-test/v1";
   function Verify (Sig, Msg : Address; Len : U64; Pub : Address) return Interfaces.C.int with
      Import,
      Convention    => C,
      External_Name => "crypto_sign_ed25519_verify_detached";
   procedure Hash (Dest, Msg : Address; Len : U64) with
      Import,
      Convention    => C,
      External_Name => "crypto_hash_sha256";
   function Valid_Disk_Header (Header : Sector) return Boolean is
     (Matches (Header, 0, Disk_Magic)
      and then Header (Disk_Magic'Length .. Header'Last) = (Disk_Magic'Length .. Header'Last => 0));
   function Encode (Generation : U64; Text : String; Raw : out Sector) return Boolean is
   begin
      Raw := (others => 0);
      if Generation = 0 or else Text'Length not in 1 .. 160 then
         return False;
      end if;
      for Ch of Text loop
         if Character'Pos (Ch) not in 32 .. 126 then
            return False;
         end if;
      end loop;
      Put_Text (Raw, 0, Domain);
      Put_Number (Raw, 32, 8, Generation);
      Put_Number (Raw, 40, 2, U64 (Text'Length));
      Put_Text (Raw, 42, Text);
      return True;
   end Encode;
   function Raw_Valid (Raw : Sector; Release_Key : Key) return Boolean is
      Len : constant Natural := Natural (Number (Raw, 40, 2));
   begin
      if not Matches (Raw, 0, Domain)
        or else Raw (27 .. 31) /= (27 .. 31 => 0)
        or else Number (Raw, 32, 8) = 0
        or else Len not in 1 .. 160
      then
         return False;
      end if;
      for I in 42 .. 41 + Len loop
         if Raw (I) not in 32 .. 126 then
            return False;
         end if;
      end loop;
      for I in 42 + Len .. 447 loop
         if Raw (I) /= 0 then
            return False;
         end if;
      end loop;
      return Verify (Raw (448)'Address, Raw'Address, 448, Release_Key'Address) = 0;
   end Raw_Valid;
   function Describe (Raw : Sector) return Description is
      D : Bytes (0 .. 71);
   begin
      Put_Text (D, 0, Policy);
      D (32 .. 39) := Raw (32 .. 39);
      Hash (D (40)'Address, Raw'Address, 512);
      return D;
   end Describe;
   function Release_OK (N : Note; Release_Key : Key) return Boolean is
   begin
      return Matches (N, 0, Policy)
        and then Number (N, 32, 8) /= 0
        and then Verify (N (72)'Address, N'Address, 72, Release_Key'Address) = 0;
   end Release_OK;
   function Offer_OK (M : Manifest; Release_Key, Test_Key : Key) return Boolean is
   begin
      return Release_Key /= Test_Key
        and then Release_OK (M (0 .. 135), Release_Key)
        and then Verify (M (136)'Address, M'Address, 136, Test_Key'Address) = 0;
   end Offer_OK;
   function Join
     (Raw                   :     Sector;
      M                     :     Manifest;
      Release_Key, Test_Key :     Key;
      Bundle                : out Sector) return Boolean
   is
   begin
      if not Offer_OK (M, Release_Key, Test_Key)
        or else not Raw_Valid (Raw, Release_Key)
        or else Describe (Raw) /= M (0 .. 71)
      then
         return False;
      end if;
      Bundle              := Raw;
      Bundle (208 .. 407) := M;
      return True;
   end Join;
   function Installed (Bundle : Sector; Release_Key, Test_Key : Key) return Boolean is
      Raw : Sector            := Bundle;
      M   : constant Manifest := Raw (208 .. 407);
   begin
      Raw (208 .. 407) := (others => 0);
      return Offer_OK (M, Release_Key, Test_Key)
        and then Raw_Valid (Raw, Release_Key)
        and then Describe (Raw) = M (0 .. 71);
   end Installed;
   function Blob_Path (M : Manifest) return Resource_Path is
      Hex  : constant String (1 .. 16) := "0123456789abcdef";
      Path : String (1 .. 71);
   begin
      Path (1 .. 7) := "/blobs/";
      for I in 0 .. 31 loop
         Path (8 + 2 * I) := Hex (1 + Natural (M (40 + I) / 16));
         Path (9 + 2 * I) := Hex (1 + Natural (M (40 + I) mod 16));
      end loop;
      return Path;
   end Blob_Path;
end Components;
