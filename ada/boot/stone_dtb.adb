with Ada.Command_Line; use Ada.Command_Line;
with Ada.Streams;
with Ada.Streams.Stream_IO;
with Ada.Text_IO;
with Boot_Trees;       use Boot_Trees;
procedure Stone_DTB is
   package IO renames Ada.Streams.Stream_IO;
   use type IO.Count;
   use type Ada.Streams.Stream_Element_Offset;
   File : IO.File_Type;
begin
   if Argument_Count /= 1 then
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "Usage: stone-dtb BOARD.dtb");
      Set_Exit_Status (Failure);
      return;
   end if;
   IO.Open (File, IO.In_File, Argument (1));
   if IO.Size (File) not in 40 .. Maximum_Size then
      IO.Close (File);
      Ada.Text_IO.Put_Line ("INVALID_TREE");
      Set_Exit_Status (Failure);
      return;
   end if;
   declare
      Size  : constant Natural := Natural (IO.Size (File));
      Data  : Blob (0 .. Size - 1);
      Bytes : Ada.Streams.Stream_Element_Array (1 .. Ada.Streams.Stream_Element_Offset (Size)) with
         Import,
         Address => Data'Address;
      Last   : Ada.Streams.Stream_Element_Offset;
      Result : Identity := Invalid_Tree;
   begin
      IO.Read (File, Bytes, Last);
      IO.Close (File);
      if Last = Bytes'Last then
         Result := Inspect (Data);
      end if;
      Ada.Text_IO.Put_Line (Result'Image);
      if Result = Invalid_Tree then
         Set_Exit_Status (Failure);
      end if;
   end;
exception
   when IO.Name_Error | IO.Use_Error | IO.Device_Error | IO.End_Error =>
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "Could not read device tree");
      Set_Exit_Status (Failure);
end Stone_DTB;
