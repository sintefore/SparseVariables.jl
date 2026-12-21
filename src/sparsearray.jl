
abstract type AbstractSparseArray{T,N} <: AbstractArray{T,N} end

function Base.getindex(
    sa::AbstractSparseArray{T,N},
    idx::NTuple{N,Any},
) where {T,N}
    return get(_data(sa), idx, zero(T))
end

function Base.getindex(
    sa::AbstractSparseArray{T,N},
    idx::NamedTuple,
) where {T,N}
    return select(sa, idx)
end

function Base.getindex(sa::AbstractSparseArray{T,N}, idx...) where {T,N}
    length(idx) != N && throw(BoundsError(sa, idx))
    return _getindex(sa, idx)
end

function Base.setindex!(
    sa::AbstractSparseArray{T,N},
    val,
    idx::NTuple{N,Any},
) where {T,N}
    return set!(_data(sa), idx, val)
end

function Base.setindex!(sa::AbstractSparseArray{T,N}, val, idx...) where {T,N}
    length(idx) != N && throw(BoundsError(sa, idx))
    return setindex!(sa, val, idx)
end

Base.keys(sa::AbstractSparseArray) = keys(_data(sa))

# The type shown in `summary` (and so in a `BoundsError`).
_summary_type(sa::AbstractSparseArray) = typeof(sa)

function Base.summary(io::IO, sa::AbstractSparseArray)
    num_entries = length(sa)
    return print(
        io,
        _summary_type(sa),
        " with ",
        num_entries,
        isone(num_entries) ? " entry" : " entries",
    )
end
Base.length(sa::AbstractSparseArray) = length(_data(sa))
Base.sum(sa::AbstractSparseArray) = sum(_data(sa))

# Entries are printed as `{k = v, …}`, each key and value with its own `show`.
# Written out instead of using Base's or Dictionaries' container printing, which
# is not trim-safe (it reads `IOContext` keys and element types at run time).
function _show_key(io::IO, k::Tuple)
    print(io, '(')
    _show_elems(io, k)
    length(k) == 1 && print(io, ',')
    return print(io, ')')
end
_show_key(io::IO, k) = _show_elem(io, k)
_show_elems(::IO, ::Tuple{}) = nothing
_show_elems(io::IO, k::Tuple{Any}) = _show_elem(io, first(k))
function _show_elems(io::IO, k::Tuple)
    _show_elem(io, first(k))
    print(io, ", ")
    return _show_elems(io, Base.tail(k))
end
_show_elem(io::IO, x) = show(io, x)
# `show` of a Symbol or of a function (in a slice's mask) is not trim-safe
_show_elem(io::IO, x::Symbol) = print(io, ':', x)
_show_elem(io::IO, f::Function) = print(io, nameof(f))
_show_elem(io::IO, ::Colon) = print(io, "Colon()")

# Print the pairs `ps` (`n` of them) as `{k = v, …}` (`op`, `eq`, `cl`); if
# `truncate` and more than 20, the first 10 and the last 10 on two lines with
# `⋮` between them.
function _show_entries(
    io::IO,
    ps,
    n::Int,
    truncate::Bool,
    op::Char = '{',
    eq::String = " = ",
    cl::Char = '}',
)
    cut = truncate && n > 20
    print(io, op)
    for (i, (k, v)) in enumerate(ps)
        cut && 10 < i <= n - 10 && continue
        _show_key(io, k)
        print(io, eq)
        _show_elem(io, v)
        if i == n
            print(io, cl)
        elseif cut && i == 10
            print(io, cl, "\n ⋮\n", op)
        else
            print(io, ", ")
        end
    end
    n == 0 && print(io, cl)
    return
end

function Base.show(io::IO, ::MIME"text/plain", sa::AbstractSparseArray)
    summary(io, sa)
    if !iszero(length(_data(sa)))
        println(io, ":")
        _show_entries(io, pairs(_data(sa)), length(_data(sa)), true)
    end
    return
end
function Base.show(io::IO, sa::AbstractSparseArray)
    return _show_entries(io, pairs(_data(sa)), length(_data(sa)), false)
end

Base.eachindex(sa::AbstractSparseArray) = keys(_data(sa))

function Base.firstindex(sa::AbstractSparseArray, d)
    return minimum(x -> x[d], _data(sa).indices)
end
function Base.lastindex(sa::AbstractSparseArray, d)
    return maximum(x -> x[d], _data(sa).indices)
end

function select(
    sa::AbstractSparseArray{T,N},
    pattern::NTuple{N,Any},
) where {T,N}
    return select(keys(sa), pattern)
end

function select(
    sa::AbstractSparseArray{T,N},
    pattern...;
    cache = true,
) where {T,N}
    length(pattern) != N && throw(BoundsError(sa, pattern))
    return select_test(sa, pattern, cache)
end

"""
    SparseArray{T,N, K <: NTuple{N,Any} }
Implementation of an AbstractSparseArray where data is stored
in a dictionary.
"""
struct SparseArray{T,N,K<:NTuple{N,Any}} <: AbstractSparseArray{T,N}
    data::Dictionary{K,T}
end

function SparseArray(d::Dict{K,T}) where {T,N,K<:NTuple{N,Any}}
    return SparseArray(Dictionary(d))
end

function SparseArray(d::Dict{S,T}) where {S,T}
    dd = Dict((key,) => val for (key, val) in d)
    return SparseArray(Dictionary(dd))
end

function SparseArray{T,N}() where {T,N}
    return SparseArray(Dictionary{NTuple{N,Any},T}())
end

function SparseArray{T,N,K}() where {T,N,K<:NTuple{N,Any}}
    return SparseArray(Dictionary{K,T}())
end

_data(sa::SparseArray) = sa.data

# ------------------------------------------------------------------------------
# _keytype interface
# Each concrete AbstractSparseArray subtype must implement _keytype(::Type{<:SA}).
# ------------------------------------------------------------------------------

"""
    _keytype(sa)  /  _keytype(::Type{<:AbstractSparseArray})

Return the key tuple type used by the sparse array. Required by `slice` and
broadcasting. Implement `_keytype(::Type{MySA})` for every concrete subtype.
"""
function _keytype(::Type{<:AbstractSparseArray})
    return error(
        "_keytype not implemented for this AbstractSparseArray subtype",
    )
end
_keytype(sa::AbstractSparseArray) = _keytype(typeof(sa))
_keytype(::Type{<:SparseArray{T,N,K}}) where {T,N,K} = K

Base.haskey(sa::AbstractSparseArray, k) = haskey(_data(sa), k)
