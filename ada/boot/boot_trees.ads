with Interfaces;
package Boot_Trees with
     Pure is
   subtype Byte is Interfaces.Unsigned_8;
   type Blob is array (Natural range <>) of Byte with
        Component_Size => 8;
   Maximum_Size : constant := 2 * 1024 * 1024;
   type Identity is (Invalid_Tree, Other_Board, QEMU_Virt, Qualcomm_Alor);
   --  A family identifier describes the root node. It does not identify a handset SKU.
   function Inspect (Data : Blob) return Identity;
   type Property_View is record
      Found, Ambiguous : Boolean := False;
      Offset, Length   : Natural := 0;
   end record;
   function Property (Data : Blob; Path, Name : String) return Property_View;
end Boot_Trees;
