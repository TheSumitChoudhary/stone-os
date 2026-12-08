with Ada.Text_IO; use Ada.Text_IO;
with Boot_Trees;  use Boot_Trees;
with Interfaces;  use Interfaces;
procedure Boot_Tree_Tests is
   -- An independently constructed v17 tree with one root compatibility property.
   Tree : Blob (0 .. 110) := (others => 0);
   procedure Set_Word (Offset : Natural; V : Unsigned_32) is
   begin
      for I in 0 .. 3 loop
         Tree (Offset + I) := Byte (Shift_Right (V, 8 * (3 - I)) and 255);
      end loop;
   end Set_Word;
   procedure Text (Offset : Natural; Value : String) is
   begin
      for I in Value'Range loop
         Tree (Offset + (I - Value'First)) := Character'Pos (Value (I));
      end loop;
   end Text;
   State : Unsigned_32 := 16#5354_4F4E#;
   function Next_Byte return Byte is
   begin
      State := State xor Shift_Left (State, 13);
      State := State xor Shift_Right (State, 17);
      State := State xor Shift_Left (State, 5);
      return Byte (State and 255);
   end Next_Byte;
begin
   Set_Word (0, 16#D00D_FEED#);
   Set_Word (4, Tree'Length);
   Set_Word (8, 56);
   Set_Word (12, 100);
   Set_Word (16, 40);
   Set_Word (20, 17);
   Set_Word (24, 16);
   Set_Word (32, 11);
   Set_Word (36, 44);
   Set_Word (56, 1);
   Set_Word (64, 3);
   Set_Word (68, 10);
   Text (76, "qcom,alor" & ASCII.NUL);
   Set_Word (88, 2);
   Set_Word (92, 4);
   Set_Word (96, 9);
   Text (100, "compatible" & ASCII.NUL);
   pragma Assert (Inspect (Tree) = Qualcomm_Alor);
   for I in Tree'Range loop
      declare
         Data : Blob (Tree'Range) := Tree;
      begin
         for V in Byte loop
            Data (I) := V;
            pragma Assert (Inspect (Data) /= QEMU_Virt);
         end loop;
      end;
   end loop;
   Put_Line ("PASS 28,416 single-byte tree substitutions preserve board separation");
   for Trial in 1 .. 10_000 loop
      declare
         Data   : Blob (Tree'Range) := Tree;
         Offset : Natural;
      begin
         for I in 1 .. 8 loop
            Offset        := Natural (Next_Byte) mod Data'Length;
            Data (Offset) := Next_Byte;
         end loop;
         pragma Assert (Inspect (Data) /= QEMU_Virt);
      end;
   end loop;
   Put_Line ("PASS 10,000 seeded multi-field tree mutations complete with checks enabled");
end Boot_Tree_Tests;
