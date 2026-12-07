with System.Storage_Elements;
package body Board is
   use type U32;
   use type U64;
   function Physical (A : Address) return U64 is (U64 (System.Storage_Elements.To_Integer (A)));
   procedure Console (Text : String) is
   begin
      for C of Text loop
         while (Read32 (16#0900_0018#) and 32) /= 0 loop
            null;
         end loop;
         Write32 (16#0900_0000#, Character'Pos (C));
      end loop;
   end Console;
   procedure Line (Text : String) is
   begin
      Console (Text);
      Console ((1 => ASCII.LF));
   end Line;
   procedure Num (N : U64; Base : Positive := 10) is
      Buf : String (1 .. 64);
      P   : Natural         := Buf'Last;
      V   : U64             := N;
      Hex : constant String := "0123456789abcdef";
   begin
      loop
         Buf (P) := Hex (1 + Natural (V mod U64 (Base)));
         V       := V / U64 (Base);
         exit when V = 0;
         P := P - 1;
      end loop;
      Console (Buf (P .. Buf'Last));
   end Num;
end Board;
