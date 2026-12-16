import Darwin
import Winch

exit(WinchEntryPoint.runSwitcher(arguments: Array(CommandLine.arguments.dropFirst())))
