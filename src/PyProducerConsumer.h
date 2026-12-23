// PythonScript.macos — PyProducerConsumer.h
// Portable rewrite of the upstream Win32 producer/consumer (events + mutex +
// CreateThread) on std::thread / std::mutex / std::condition_variable. The
// interface is unchanged; one addition: subclasses record the CPython thread
// ident of the consumer (PyThread_get_thread_ident(), under the GIL) in
// setConsumerPythonIdent() so stopScript/stopStatement can target
// PyThreadState_SetAsyncExc at the right interpreter thread. On Windows the
// OS thread id doubled as the Python ident; on macOS they differ, so the
// ident is captured where the script actually runs.
#ifndef _PYPRODUCER_H
#define _PYPRODUCER_H
#include "DebugTrace.h"

#include <thread>
#include <mutex>
#include <condition_variable>
#include <atomic>
#include <queue>
#include <memory>

namespace NppPythonScript
{

template<typename DataT>
class PyProducerConsumer
{
public:
	PyProducerConsumer()
		: m_consuming(false),
		  m_shutdown(false),
		  m_consumerPythonIdent(0)
	{}

	virtual ~PyProducerConsumer() { stopConsumer(); }

	void startConsumer()
	{
		std::lock_guard<std::mutex> lk(m_mutex);
		if (!m_thread.joinable())
		{
			m_shutdown = false;
			m_thread = std::thread([this] { consumer(); });
		}
	}

	void stopConsumer()
	{
		{
			std::lock_guard<std::mutex> lk(m_mutex);
			m_shutdown = true;
		}
		m_available.notify_all();
		if (m_thread.joinable())
		{
			// Never join from the consumer thread itself (destructor safety).
			if (m_thread.get_id() == std::this_thread::get_id())
				m_thread.detach();
			else
				m_thread.join();
		}
	}

	bool consumerBusy() { return m_consuming; }

protected:
	bool produce(std::shared_ptr<DataT> data)
	{
		{
			std::lock_guard<std::mutex> lk(m_mutex);
			m_queue.push(data);
		}
		m_available.notify_one();
		return true;
	}

	virtual void consume(std::shared_ptr<DataT> data) = 0;
	virtual void queueComplete() { }

	// CPython ident of the consumer thread while it executes (0 when idle or
	// not yet recorded). Subclasses call setConsumerPythonIdent() from
	// consume(), under the GIL, with PyThread_get_thread_ident().
	unsigned long getConsumerThreadID() { return m_consumerPythonIdent; }
	void setConsumerPythonIdent(unsigned long ident) { m_consumerPythonIdent = ident; }

private:
	PyProducerConsumer(const PyProducerConsumer&) = delete;
	PyProducerConsumer& operator=(const PyProducerConsumer&) = delete;

	void consumer()
	{
		for (;;)
		{
			std::shared_ptr<DataT> data;
			bool queueEmptyAfterPop = false;
			{
				std::unique_lock<std::mutex> lk(m_mutex);
				m_available.wait(lk, [this] { return m_shutdown || !m_queue.empty(); });
				if (m_shutdown)
					break;          // shutdown drops whatever is queued (parity)
				m_consuming = true;
				data = m_queue.front();
				m_queue.pop();
				queueEmptyAfterPop = m_queue.empty();
			}

			try {
				consume(data);
			} catch (...) {
				// Parity with upstream: a throwing consumer never kills the thread.
			}

			if (queueEmptyAfterPop)
			{
				bool nowIdle = false;
				{
					std::lock_guard<std::mutex> lk(m_mutex);
					if (m_queue.empty())
					{
						m_consuming = false;
						nowIdle = true;
					}
				}
				// Outside the lock: queueComplete reaches UI code that may
				// dispatch to the main thread, which may itself be in
				// produce() waiting on m_mutex.
				if (nowIdle)
					queueComplete();
			}
		}
		m_consuming = false;
	}

	std::mutex                        m_mutex;
	std::condition_variable           m_available;
	std::queue<std::shared_ptr<DataT>> m_queue;
	std::thread                       m_thread;
	std::atomic<bool>                 m_consuming;
	bool                              m_shutdown;
	std::atomic<unsigned long>        m_consumerPythonIdent;
};

}

#endif
