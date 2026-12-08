with Interfaces; use Interfaces;
package body Boot_Trees is
   function Inspect (Data : Blob) return Identity is
      B : Blob renames Data;
      function Word
        (P : Natural) return Unsigned_32 is
        (Shift_Left (Unsigned_32 (B (P)), 24) or
         Shift_Left (Unsigned_32 (B (P + 1)), 16) or
         Shift_Left (Unsigned_32 (B (P + 2)), 8) or
         Unsigned_32 (B (P + 3)));
      function Equal (P, N : Natural; S : String) return Boolean is
      begin
         if N /= S'Length then
            return False;
         end if;
         for I in S'Range loop
            if B (P + (I - S'First)) /= Character'Pos (S (I)) then
               return False;
            end if;
         end loop;
         return True;
      end Equal;
      function After_String (P, Limit : Natural) return Natural is
         I : Natural := P;
      begin
         while I < Limit and then B (I) /= 0 loop
            I := I + 1;
         end loop;
         return I;
      end After_String;
      type Natural_Offsets is array (Positive range <>) of Natural;
      Total, Nodes, Names, Reserves, Names_End, Nodes_End        : Natural;
      Pos, Depth, Length, Key, Last, First                       : Natural;
      Token                                                      : Unsigned_32;
      Root_Seen, Have_Compatible, Qemu, Alor, Properties_Allowed : Boolean := False;
   begin
      if B'First /= 0
        or else B'Length < 40
        or else Word (0) /= 16#D00D_FEED#
        or else Word (4) < 40
        or else Word (4) > Maximum_Size
        or else Word (4) > Unsigned_32 (B'Length)
        or else Word (20) < 17
        or else Word (24) > 17
        or else Word (24) > Word (20)
      then
         return Invalid_Tree;
      end if;
      Total := Natural (Word (4));
      for Offset of Natural_Offsets'(8, 12, 16, 32, 36) loop
         if Word (Offset) > Unsigned_32 (Total) then
            return Invalid_Tree;
         end if;
      end loop;
      Nodes     := Natural (Word (8));
      Names     := Natural (Word (12));
      Reserves  := Natural (Word (16));
      Names_End := Names + Natural (Word (32));
      Nodes_End := Nodes + Natural (Word (36));
      if Reserves < 40
        or else Reserves mod 8 /= 0
        or else Nodes mod 4 /= 0
        or else Reserves + 16 > Nodes
        or else Nodes_End > Names
        or else Names_End > Total
      then
         return Invalid_Tree;
      end if;
      Pos := Reserves;
      loop
         if Pos + 16 > Nodes then
            return Invalid_Tree;
         end if;
         exit when B (Pos .. Pos + 15) = (0 .. 15 => 0);
         Pos := Pos + 16;
      end loop;
      Pos   := Nodes;
      Depth := 0;
      while Pos + 4 <= Nodes_End loop
         Token := Word (Pos);
         Pos   := Pos + 4;
         case Token is
            when 1 => -- FDT_BEGIN_NODE
               Last := After_String (Pos, Nodes_End);
               if Last = Nodes_End
                 or else (Depth = 0 and then (Root_Seen or Last /= Pos))
                 or else (Depth > 0 and then Last = Pos)
               then
                  return Invalid_Tree;
               end if;
               Root_Seen          := True;
               Properties_Allowed := True;
               Depth              := Depth + 1;
               Pos                := (Last + 4) / 4 * 4;
            when 2 => -- FDT_END_NODE
               if Depth = 0 then
                  return Invalid_Tree;
               end if;
               Depth              := Depth - 1;
               Properties_Allowed := False;
            when 3 => -- FDT_PROP
               if Depth = 0
                 or else not Properties_Allowed
                 or else Pos + 8 > Nodes_End
                 or else Word (Pos) > Unsigned_32 (Nodes_End - Pos - 8)
                 or else Word (Pos + 4) >= Unsigned_32 (Names_End - Names)
               then
                  return Invalid_Tree;
               end if;
               Length := Natural (Word (Pos));
               Key    := Names + Natural (Word (Pos + 4));
               Pos    := Pos + 8;
               -- A valid property name is nonempty and terminated in the names block.
               -- Only the root compatible key is consumed by this classifier.
               if B (Key) = 0 or else B (Names_End - 1) /= 0 then
                  return Invalid_Tree;
               end if;
               if Depth = 1
                 and then Key + 11 <= Names_End
                 and then B (Key + 10) = 0
                 and then Equal (Key, 10, "compatible")
               then
                  if Have_Compatible or else Length = 0 then
                     return Invalid_Tree;
                  end if;
                  Have_Compatible := True;
                  First           := Pos;
                  while First < Pos + Length loop
                     Last := After_String (First, Pos + Length);
                     if Last = First or else Last = Pos + Length then
                        return Invalid_Tree;
                     end if;
                     Qemu  := Qemu or else Equal (First, Last - First, "linux,dummy-virt");
                     Alor  := Alor or else Equal (First, Last - First, "qcom,alor");
                     First := Last + 1;
                  end loop;
               end if;
               Pos := (Pos + Length + 3) / 4 * 4;
            when 4 =>
               null; -- FDT_NOP
            when 9 => -- FDT_END
               if not Root_Seen
                 or else Depth /= 0
                 or else Pos /= Nodes_End
                 or else (Qemu and Alor)
               then
                  return Invalid_Tree;
               elsif Qemu then
                  return QEMU_Virt;
               elsif Alor then
                  return Qualcomm_Alor;
               else
                  return Other_Board;
               end if;
            when others =>
               return Invalid_Tree;
         end case;
      end loop;
      return Invalid_Tree;
   end Inspect;
end Boot_Trees;
