// One calculation at a time in server/worker.js, with Numara's calcTimeout: when a line runs
// too long, emit 'timeout' with the line being evaluated so the editor can ask what to do.
import { EventEmitter } from 'node:events'
import { Worker } from 'node:worker_threads'

export class Calculator extends EventEmitter {
  constructor() {
    super()
    this.taskId = 0
    this.running = null // { taskId, payload }
    this.timer = null
    this.formulajsKeys = []
    this.validations = new Map() // id → resolve
    this.progress = new Int32Array(new SharedArrayBuffer(4))
    this.spawn()
  }

  spawn() {
    this.worker = new Worker(new URL('./worker.js', import.meta.url))
    this.worker.on('message', (msg) => this.onMessage(msg))
    this.worker.on('error', (err) => {
      this.running = null
      this.restart()
      this.emit('crash', err)
    })
  }

  restart() {
    clearTimeout(this.timer)
    this.worker.removeAllListeners()
    this.worker.terminate()
    this.running = null
    for (const resolve of this.validations.values()) resolve([])
    this.validations.clear()
    this.spawn()
  }

  get busy() {
    return this.running !== null
  }

  calculate(payload) {
    const taskId = ++this.taskId
    Atomics.store(this.progress, 0, -1)
    this.running = { taskId, payload }
    this.armTimeout()
    this.worker.postMessage({ type: 'calculate', taskId, ...payload, sharedBuffer: this.progress.buffer })
  }

  armTimeout() {
    clearTimeout(this.timer)
    const seconds = parseInt(this.running.payload.settings?.calcTimeout, 10) || 10
    this.timer = setTimeout(() => {
      if (this.running) this.emit('timeout', { line: Atomics.load(this.progress, 0) })
    }, seconds * 1000)
  }

  /** Keep waiting for the running calculation. */
  wait() {
    if (this.running) this.armTimeout()
  }

  /** Abandon the running calculation (kills the worker). */
  cancel() {
    this.restart()
  }

  onMessage(msg) {
    if (msg.type === 'formulajs') {
      this.formulajsKeys = msg.keys
    } else if (msg.type === 'validated') {
      this.validations.get(msg.id)?.(msg.errors)
      this.validations.delete(msg.id)
    } else if (msg.type === 'result') {
      if (!this.running || msg.taskId !== this.running.taskId) return
      clearTimeout(this.timer)
      this.running = null
      this.emit('result', msg)
    }
  }

  /** Check user-defined function or unit items; resolves to [{index, message}]. */
  validate(kind, items, currencies) {
    const id = ++this.taskId
    return new Promise((resolve) => {
      this.validations.set(id, resolve)
      this.worker.postMessage({ type: 'validate', id, kind, items, currencies })
    })
  }

  clearCache() {
    this.worker.postMessage({ type: 'clearCache' })
  }

  close() {
    clearTimeout(this.timer)
    this.worker.removeAllListeners()
    this.worker.terminate()
  }
}
