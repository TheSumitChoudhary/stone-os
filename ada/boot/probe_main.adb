with Boot_Trees;              use Boot_Trees;
with Interfaces;              use Interfaces;
with System.Storage_Elements; use System.Storage_Elements;
function Probe_Main (Tree : System.Address) return Unsigned_32 is
   P : constant Integer_Address := To_Integer (Tree);
begin
   -- The boot protocol supplies a mapped DTB. Validate its prefix before creating
   -- the bounded view; an inaccessible firmware pointer is outside this contract.
   if P = 0 or else P mod 8 /= 0 or else P > Integer_Address'Last - 39 then
      return 0;
   end if;
   declare
      Header : Blob (0 .. 7) with
         Import,
         Address => Tree;
      Size : Unsigned_32 := 0;
   begin
      if Header (0 .. 3) /= Blob'(16#D0#, 16#0D#, 16#FE#, 16#ED#) then
         return 0;
      end if;
      for I in 4 .. 7 loop
         Size := Shift_Left (Size, 8) or Unsigned_32 (Header (I));
      end loop;
      if Size not in 40 .. Maximum_Size
        or else P > Integer_Address'Last - Integer_Address (Size - 1)
      then
         return 0;
      end if;
      declare
         Data : Blob (0 .. Natural (Size) - 1) with
            Import,
            Address => Tree;
      begin
         return Identity'Pos (Inspect (Data));
      end;
   end;
end Probe_Main;
