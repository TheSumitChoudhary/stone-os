with Ada.Command_Line; use Ada.Command_Line;
with Ada.Streams;
with Ada.Streams.Stream_IO;
with Ada.Text_IO;
with Native_Boards;
with Boot_Trees;       use Boot_Trees;
procedure Stone_DTB is
   package IO renames Ada.Streams.Stream_IO;
   use type IO.Count;
   use type Ada.Streams.Stream_Element_Offset;
   File : IO.File_Type;
begin
   if Argument_Count not in 1 .. 2
     or else (Argument_Count = 2 and then Argument (1) /= "--board")
   then
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "Usage: stone-dtb [--board] BOARD.dtb");
      Set_Exit_Status (Failure);
      return;
   end if;
   IO.Open (File, IO.In_File, Argument (Argument_Count));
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
      if Argument_Count = 2 and then Result /= Invalid_Tree then
         declare
            Kind : constant Native_Boards.Board_Kind := Native_Boards.Identify (Data);
            use type Native_Boards.Board_Kind;
         begin
            Ada.Text_IO.Put_Line (Kind'Image);
            if Kind = Native_Boards.Unsupported then
               Set_Exit_Status (Failure);
            end if;
         end;
      else
         Ada.Text_IO.Put_Line (Result'Image);
      end if;
      if Result = Invalid_Tree then
         Set_Exit_Status (Failure);
      end if;
   end;
exception
   when IO.Name_Error | IO.Use_Error | IO.Device_Error | IO.End_Error =>
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "Could not read device tree");
      Set_Exit_Status (Failure);
end Stone_DTB;
