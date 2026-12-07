with Interfaces; use Interfaces;
package body Stone_Types is
   function Number (Data : Bytes; Offset, Size : Natural) return U64 is
      V : U64 := 0;
   begin
      for I in reverse 0 .. Size - 1 loop
         V := Shift_Left (V, 8) or U64 (Data (Offset + I));
      end loop;
      return V;
   end Number;
   procedure Put_Number (Data : in out Bytes; Offset, Size : Natural; Value : U64) is
      V : U64 := Value;
   begin
      for I in 0 .. Size - 1 loop
         Data (Offset + I) := U8 (V and 255);
         V                 := Shift_Right (V, 8);
      end loop;
   end Put_Number;
   function Matches (Data : Bytes; Offset : Natural; Text : String) return Boolean is
   begin
      for I in Text'Range loop
         if Data (Offset + I - Text'First) /= Character'Pos (Text (I)) then
            return False;
         end if;
      end loop;
      return True;
   end Matches;
   procedure Put_Text (Data : in out Bytes; Offset : Natural; Text : String) is
   begin
      for I in Text'Range loop
         Data (Offset + I - Text'First) := Character'Pos (Text (I));
      end loop;
   end Put_Text;
   function Decimal (N : U64) return String is
      Buf : String (1 .. 20);
      I   : Natural := Buf'Last;
      V   : U64     := N;
   begin
      loop
         Buf (I) := Character'Val (48 + V mod 10);
         V       := V / 10;
         exit when V = 0;
         I := I - 1;
      end loop;
      return Buf (I .. Buf'Last);
   end Decimal;
end Stone_Types;
