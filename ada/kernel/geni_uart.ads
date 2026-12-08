with Interfaces; use Interfaces;
generic
   with function Read (Offset : Unsigned_32) return Unsigned_32;
   with procedure Write (Offset, Value : Unsigned_32);
   Poll_Limit : Positive;
package GENI_UART is
   type Receive_State is private;
   function Open return Boolean;
   function Put (C : Character) return Boolean;
   type Read_Result is (Empty, Received, Failed);
   procedure Poll (State : in out Receive_State; Result : out Read_Result; C : out Character);
private
   type Receive_State is record
      Word  : Unsigned_32          := 0;
      Count : Natural range 0 .. 4 := 0;
   end record;
end GENI_UART;
