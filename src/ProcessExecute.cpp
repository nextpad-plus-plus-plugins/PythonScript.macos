// PythonScript.macos — ProcessExecute.cpp (POSIX rewrite)
// console.run(...): spawn "/bin/sh -c <commandLine>", stream stdout/stderr
// into the Python file objects (console / sys.stderr), return the exit code.
// Readers run on their own threads and take the GIL only around each write,
// so output interleaves live while the interpreter stays responsive.

#include "stdafx.h"
#include "ProcessExecute.h"
#include "GILManager.h"

#include <spawn.h>
#include <sys/wait.h>
#include <thread>

extern char **environ;

const char *ProcessExecute::STREAM_NAME_STDOUT = "out";
const char *ProcessExecute::STREAM_NAME_STDERR = "err";

ProcessExecute::ProcessExecute()
{
}

ProcessExecute::~ProcessExecute()
{
}

bool ProcessExecute::isWindowsNT()
{
	return false;
}

namespace
{
	// Takes a raw PyObject* with an ALREADY-OWNED reference (incref'd by the
	// caller under the GIL) and releases it under the GIL when done — a
	// boost::python::object by value would be copied/destroyed on threads
	// that may not hold the GIL.
	void pumpPipe(int fd, PyObject *pyFile)
	{
		char buffer[4096];
		for (;;)
		{
			ssize_t n = ::read(fd, buffer, sizeof(buffer));
			if (n <= 0)
				break;
			NppPythonScript::GILLock gilLock;
			try
			{
				boost::python::object file(boost::python::handle<>(boost::python::borrowed(pyFile)));
				file.attr("write")(boost::python::str(buffer, (size_t)n));
			}
			catch (...)
			{
				if (PyErr_Occurred()) PyErr_Print();
			}
		}
		::close(fd);
		NppPythonScript::GILLock gilLock;
		Py_DECREF(pyFile);
	}
}

DWORD ProcessExecute::execute(const TCHAR *commandLine,
                              boost::python::object pyStdout,
                              boost::python::object pyStderr,
                              boost::python::object /*pyStdin*/,
                              bool /*spoolToFile*/)
{
	if (!commandLine || !*commandLine)
		throw process_start_exception("Empty command line");

	int outPipe[2] = {-1, -1};
	int errPipe[2] = {-1, -1};
	if (::pipe(outPipe) != 0)
		throw process_start_exception("Could not create stdout pipe");
	if (::pipe(errPipe) != 0)
	{
		::close(outPipe[0]); ::close(outPipe[1]);
		throw process_start_exception("Could not create stderr pipe");
	}

	posix_spawn_file_actions_t actions;
	posix_spawn_file_actions_init(&actions);
	posix_spawn_file_actions_adddup2(&actions, outPipe[1], STDOUT_FILENO);
	posix_spawn_file_actions_adddup2(&actions, errPipe[1], STDERR_FILENO);
	posix_spawn_file_actions_addclose(&actions, outPipe[0]);
	posix_spawn_file_actions_addclose(&actions, errPipe[0]);
	posix_spawn_file_actions_addclose(&actions, outPipe[1]);
	posix_spawn_file_actions_addclose(&actions, errPipe[1]);

	const char *argv[] = { "/bin/sh", "-c", commandLine, NULL };
	pid_t pid = -1;
	int rc = ::posix_spawn(&pid, "/bin/sh", &actions, NULL,
	                       const_cast<char * const *>(argv), environ);
	posix_spawn_file_actions_destroy(&actions);
	::close(outPipe[1]);
	::close(errPipe[1]);

	if (rc != 0)
	{
		::close(outPipe[0]);
		::close(errPipe[0]);
		throw process_start_exception("Could not start process");
	}

	// Hand each reader an owned reference, taken while this thread still
	// holds the GIL (console.run is called from Python).
	PyObject *rawStdout = pyStdout.ptr();
	PyObject *rawStderr = pyStderr.ptr();
	{
		NppPythonScript::GILLock gilLock;   // no-op when already held
		Py_INCREF(rawStdout);
		Py_INCREF(rawStderr);
	}

	// Pump both pipes off this thread; this thread (the console consumer,
	// NOT the UI) blocks until the child exits with the GIL released, so
	// the readers can take it per write.
	NppPythonScript::GILRelease release;

	std::thread outThread(pumpPipe, outPipe[0], rawStdout);
	std::thread errThread(pumpPipe, errPipe[0], rawStderr);

	int status = 0;
	while (::waitpid(pid, &status, 0) < 0 && errno == EINTR) {}

	outThread.join();
	errThread.join();

	if (WIFEXITED(status))
		return (DWORD)WEXITSTATUS(status);
	return (DWORD)-1;
}
