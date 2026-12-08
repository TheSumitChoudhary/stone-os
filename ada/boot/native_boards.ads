with Boot_Trees;
package Native_Boards with
     Pure is
   type Board_Kind is (Unsupported, Virt, Alor_UART, Alor_UART_SMC, Virt_SMC);
   function Identify (Data : Boot_Trees.Blob) return Board_Kind;
end Native_Boards;
